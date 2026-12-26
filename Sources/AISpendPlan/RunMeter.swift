// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Keeps one approved run inside what the person said yes to, and inside their month.
///
/// Every request goes out through `request`. Before it is sent, the most it could cost is set aside; if there is no room for that, it is not sent. When it is back, that is replaced with what it
/// really cost. So requests sent at the same time cannot count on the same dollars, and because the month's ledger is part of it, neither can two runs, and a request that was out when
/// the app quit stays counted at the most it could have cost.
///
/// `PlanApproval.startRun` makes one. It may be used from any thread.
public final class RunMeter: @unchecked Sendable {
    /// The most this run may spend.
    public let ceilingUSD: Double

    private let monthLimitUSD: Double?
    private let ledger: MonthlySpendLedger
    /// Never held while the ledger writes to the preferences, so code that hears of that change may ask this meter anything.
    private let lock = NSLock()
    private var spent = 0.0
    private var holds: [UUID: SpendHold] = [:]
    /// Goes up when a hold is settled, so a request that waits for room can tell whether anything changed since it looked.
    private var changes = 0
    private var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]

    init(ceilingUSD: Double, monthLimitUSD: Double?, ledger: MonthlySpendLedger) {
        self.ceilingUSD = ceilingUSD; self.monthLimitUSD = monthLimitUSD; self.ledger = ledger
    }

    /// What the finished requests of this run cost.
    public var spentUSD: Double { lock.withLock { spent } }
    /// What is set aside for requests that have not come back yet.
    public var heldUSD: Double { lock.withLock { held() } }

    /// Sends one request with `send`, if there is room for `worstUSD`, the most it could cost; otherwise nothing is sent and a `SpendStop` says why.
    ///
    /// `send` returns the answer with what it cost by the provider's own count (`ModelPrice.costUSD`). When it does not know the cost (nil), or throws, the request counts at `worstUSD`,
    /// because it may have been charged. When it certainly was not charged, `send` throws `NotCharged(error)`: then it counts nothing, and `error` is what the caller gets.
    ///
    /// When the only thing in the way is this run's own requests that are not back yet, it waits for them: they usually cost less than was set aside. It stops at once when there would be no room
    /// even if they all turned out free, when it is called from inside the `send` of the same run (that one cannot come back while it waits), and when its task is cancelled. A `Task.detached`
    /// started inside `send` is not known to be inside it: don't make `send` wait for a request of the same run that such a task makes.
    public func request<Answer>(worstUSD: Double?, isolation: isolated (any Actor)? = #isolation, send: () async throws -> (Answer, costUSD: Double?)) async throws -> Answer {
        let hold = try await holdWhenRoom(worstUSD)
        do {
            let (answer, cost) = try await Self.$sending.withValue(Self.sending.union([ObjectIdentifier(self)])) { try await send() }
            settle(hold, costUSD: cost)
            return answer
        } catch let error as NotCharged {
            settle(hold, costUSD: 0)
            throw error.reason
        } catch {
            settle(hold, costUSD: nil)
            throw error
        }
    }

    // MARK: Inside

    /// The runs whose `send` this task is in.
    @TaskLocal private static var sending: Set<ObjectIdentifier> = []

    func hold(_ worstUSD: Double?, at now: Date = Date()) throws(SpendStop) -> SpendHold {
        switch attempt(worstUSD, at: now) {
        case .held(let hold): return hold
        case .noRoom(let stop, _, _): throw stop
        }
    }

    func holdWhenRoom(_ worstUSD: Double?) async throws(SpendStop) -> SpendHold {
        while !Task.isCancelled {
            switch attempt(worstUSD, at: Date()) {
            case .held(let hold): return hold
            case .noRoom(let stop, let mayCome, let seen):
                guard mayCome, !Self.sending.contains(ObjectIdentifier(self)) else { throw stop }
                await change(since: seen)
            }
        }
        throw .cancelled
    }

    /// Replaces the hold with what the request cost, or counts all of it when that is not known. A hold counts once.
    func settle(_ hold: SpendHold, costUSD: Double?) {
        let waiters = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            guard holds.removeValue(forKey: hold.id) != nil else { return [] }
            let cost = knownSpend(costUSD) ?? hold.worstUSD
            spent += cost
            ledger.settle(hold.id, costUSD: cost, key: hold.monthKey)
            changes += 1
            defer { waiting = [:] }
            return Array(waiting.values)
        }
        ledger.write(hold.monthKey)
        waiters.forEach { $0.resume() }
    }

    private enum Attempt {
        case held(SpendHold)
        /// `mayCome`: there could be room once this run's own requests are back. `seen` is `changes` at that moment.
        case noRoom(SpendStop, mayCome: Bool, seen: Int)
    }

    private func attempt(_ worstUSD: Double?, at now: Date) -> Attempt {
        let key = ledger.key(for: now)
        let attempt = lock.withLock { () -> Attempt in
            guard let worst = knownSpend(worstUSD) else { return .noRoom(.notAnAmount, mayCome: false, seen: changes) }
            let used = spent + held()
            if !fits(used + worst, in: ceilingUSD) {
                return .noRoom(.aboveApproved(needed: worst, left: max(0, ceilingUSD - used)), mayCome: held() > 0 && fits(spent + worst, in: ceilingUSD), seen: changes)
            }
            let hold = SpendHold(id: UUID(), worstUSD: worst, monthKey: key)
            // A request that costs nothing takes nothing from the month, whatever the month holds.
            if worst > 0, let problem = ledger.hold(worst, id: hold.id, limitUSD: monthLimitUSD, key: key) {
                let limit = monthLimitUSD ?? 0
                switch problem {
                case .notKnown: return .noRoom(.monthNotKnown(limit: limit), mayCome: false, seen: changes)
                case .over(let used):
                    let own = held(in: key)
                    return .noRoom(.aboveMonth(needed: worst, left: max(0, limit - used), limit: limit), mayCome: own > 0 && fits(used - own + worst, in: limit), seen: changes)
                }
            }
            holds[hold.id] = hold
            return .held(hold)
        }
        ledger.write(key)
        return attempt
    }

    /// With the lock held: everything set aside, or only what is set aside in one month.
    private func held(in key: String? = nil) -> Double { holds.values.reduce(0) { key == nil || $1.monthKey == key ? $0 + $1.worstUSD : $0 } }

    private func change(since seen: Int) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let now = lock.withLock { () -> Bool in
                    if changes != seen || Task.isCancelled { return true }
                    waiting[id] = continuation
                    return false
                }
                if now { continuation.resume() }
            }
        } onCancel: {
            lock.withLock { waiting.removeValue(forKey: id) }?.resume()
        }
    }
}

/// Dollars set aside for one request.
struct SpendHold: Sendable, Equatable { let id: UUID; let worstUSD: Double; let monthKey: String }

/// Thrown by the `send` of `RunMeter.request` around the real error when the request certainly cost nothing: it was never sent, or the provider refused it before doing any work.
public struct NotCharged: Error {
    public let reason: any Error
    public init(_ reason: any Error) { self.reason = reason }
}

/// Why a request must not be sent. The run stops here and keeps every answer it has.
public enum SpendStop: Error, Sendable, Equatable {
    /// It could pass what the person approved for this run.
    case aboveApproved(needed: Double, left: Double)
    /// It could pass the person's limit for the month, or the month amount of their standing approval, whichever is lower.
    case aboveMonth(needed: Double, left: Double, limit: Double)
    /// There is a limit for the month and the ledger's figure cannot be read (`MonthlySpendLedger.correct` puts it right).
    case monthNotKnown(limit: Double)
    /// The most it could cost is not known, or is not an amount of dollars.
    case notAnAmount
    /// The task was cancelled while it waited for room.
    case cancelled
}
