// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import AISpendPlan

/// Setting money aside and counting it, one step at a time. `request` (below) is these steps in the one order an app can use them in.
@Suite struct Holds {
    let prefs = Prefs()
    func refused(_ meter: RunMeter, _ worst: Double?) -> SpendStop? { problem { () throws(SpendStop) in _ = try meter.hold(worst) } }

    @Test func aRequestThatCouldPassTheApprovedAmountIsNotSent() throws {
        let m = try meter(1, prefs), first = try m.hold(0.6)
        #expect(m.heldUSD == 0.6 && m.spentUSD == 0 && prefs.month == 0.6)
        #expect(refused(m, 0.5) == .aboveApproved(needed: 0.5, left: 0.4))
        m.settle(first, costUSD: 0.2)
        #expect(m.heldUSD == 0 && m.spentUSD == 0.2 && near(prefs.month, 0.2))
        let second = try m.hold(0.8)
        m.settle(second, costUSD: 0.8)
        #expect(near(m.spentUSD, 1) && near(prefs.month, 1))
        #expect(refused(m, 0.01) != nil)
    }

    @Test func requestsSentTogetherCannotCountOnTheSameDollars() async throws {
        let m = try meter(1, prefs)
        let sent = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<40 { group.addTask { (try? m.hold(0.1)) != nil } }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(sent == 10)
        #expect(near(m.heldUSD, 1) && near(prefs.month, 1))
    }

    @Test func runsAtTheSameTimeShareTheMonth() async throws {
        let limits = SpendingLimits(perMonthUSD: 1), meters = try (0..<5).map { _ in try meter(1, limits, prefs) }
        let sent = await withTaskGroup(of: Int.self) { group in
            for m in meters { group.addTask { (0..<10).reduce(0) { n, _ in (try? m.hold(0.1)) == nil ? n : n + 1 } } }
            return await group.reduce(0, +)
        }
        #expect(sent == 10 && near(prefs.month, 1))
    }

    @Test func aHoldCountsOnce() throws {
        let m = try meter(1, prefs), other = try meter(1, prefs), hold = try m.hold(0.3)
        other.settle(hold, costUSD: 0.3)
        #expect(other.spentUSD == 0 && m.heldUSD == 0.3 && prefs.month == 0.3)
        m.settle(hold, costUSD: 0.1); m.settle(hold, costUSD: 0.1); m.settle(hold, costUSD: nil)
        #expect(m.spentUSD == 0.1 && near(prefs.month, 0.1))
    }

    @Test func aRequestThatCostMoreThanItsMostIsCountedInFull() throws {
        let m = try meter(1, prefs)
        m.settle(try m.hold(0.5), costUSD: 1.2)
        #expect(m.spentUSD == 1.2 && near(prefs.month, 1.2))
        #expect(refused(m, 0.01) == .aboveApproved(needed: 0.01, left: 0))
    }

    @Test func anAnswerAfterMidnightIsPutRightInTheMonthItWasCounted() throws {
        let calendar = Calendar(identifier: .gregorian), december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23))!
        let january = calendar.date(byAdding: .hour, value: 2, to: december)!
        let m = try meter(1, prefs), hold = try m.hold(0.5, at: december), next = try m.hold(0.2, at: january)
        m.settle(hold, costUSD: 0.1); m.settle(next, costUSD: 0.2)
        #expect(near(prefs.ledger.spent(thisMonthAt: december), 0.1))
        #expect(near(prefs.ledger.spent(thisMonthAt: january), 0.2))
    }

    @Test func aMonthThatCannotBeReadStopsARunOnlyWhenThereIsALimitForIt() throws {
        let limited = try meter(1, SpendingLimits(perMonthUSD: 5), prefs), free = try meter(1, prefs)
        prefs.store.set("garbage", forKey: prefs.ledger.key(for: Date()))
        #expect(refused(limited, 0.1) == .monthNotKnown(limit: 5))
        free.settle(try free.hold(0.1), costUSD: 0.05)
        #expect(free.spentUSD == 0.05 && prefs.month == nil)
    }

    @Test func theLedgerSaysWhatTheMonthLeaves() throws {
        prefs.ledger.add(4.5)
        let m = try meter(0.5, SpendingLimits(perMonthUSD: 5), prefs)
        prefs.ledger.add(0.25)                                          // another feature spends meanwhile
        #expect(refused(m, 0.5) == .aboveMonth(needed: 0.5, left: 0.25, limit: 5))
        #expect(refused(m, 0.25) == nil)
    }

    @Test func whatCostsNothingGoesOutWhateverTheMonthHolds() throws {
        let limits = SpendingLimits(perRunUSD: 0, perMonthUSD: 4)
        prefs.ledger.add(5)
        let m = try meter(0, limits, prefs)
        m.settle(try m.hold(0), costUSD: 0)
        #expect(prefs.month == 5)
        prefs.store.set("garbage", forKey: prefs.ledger.key(for: Date()))
        m.settle(try m.hold(0), costUSD: nil)
        #expect(m.spentUSD == 0)
        prefs.ledger.correct(to: 5)
        m.settle(try m.hold(0), costUSD: 0.5)                           // it was not free after all
        #expect(m.spentUSD == 0.5 && prefs.month == 5.5)
        #expect(refused(m, 0.001) == .aboveApproved(needed: 0.001, left: 0))
    }

    @Test func aMostThatIsNotKnownIsNotSent() throws {
        let m = try meter(1, prefs)
        for worst in [nil, -1, .nan, .infinity] as [Double?] { #expect(refused(m, worst) == .notAnAmount) }
    }
}

@Suite struct Requests {
    let prefs = Prefs()
    struct Down: Error, Equatable {}

    @Test func itsRealCostIsWhatCounts() async throws {
        let m = try meter(1, prefs)
        let answer = try await m.request(worstUSD: 0.6) {
            #expect(m.heldUSD == 0.6 && prefs.month == 0.6)
            return ("hello", costUSD: 0.2)
        }
        #expect(answer == "hello" && m.spentUSD == 0.2 && m.heldUSD == 0 && near(prefs.month, 0.2))
    }

    @Test func oneThatMayHaveBeenChargedCountsAtItsMost() async throws {
        let m = try meter(1, prefs)
        try await m.request(worstUSD: 0.25) { ((), costUSD: nil) }
        #expect(m.spentUSD == 0.25)
        try await m.request(worstUSD: 0.25) { ((), costUSD: .nan) }
        #expect(m.spentUSD == 0.5)
        await #expect(throws: Down.self) { try await m.request(worstUSD: 0.25) { () -> (Void, costUSD: Double?) in throw Down() } }
        #expect(m.spentUSD == 0.75 && prefs.month == 0.75 && m.heldUSD == 0)
    }

    @Test func oneThatWasCertainlyNotChargedCountsNothing() async throws {
        let m = try meter(1, prefs)
        await #expect(throws: Down()) { try await m.request(worstUSD: 0.6) { () -> (Void, costUSD: Double?) in throw NotCharged(Down()) } }
        #expect(m.spentUSD == 0 && m.heldUSD == 0 && prefs.month == 0)
    }

    @Test func oneWithNoRoomIsNotSent() async throws {
        let m = try meter(1, prefs)
        for worst in [1.1, nil] as [Double?] {
            await #expect(throws: SpendStop.self) { try await m.request(worstUSD: worst) { () -> (Void, costUSD: Double?) in Issue.record("sent"); return ((), nil) } }
        }
        #expect(prefs.month == 0)
    }

    @MainActor @Test func itMayUseWhatTheCallerOwns() async throws {
        let m = try meter(1, prefs)
        var log = ["asked"]
        try await m.request(worstUSD: 0.6) { log.append("sent"); await Task.yield(); log.append("back"); return ((), costUSD: 0.1) }
        #expect(log == ["asked", "sent", "back"])
    }

    @Test(.timeLimit(.minutes(1))) func theyWaitForRoomAndAllOfThemGoOut() async throws {
        let m = try meter(1, prefs)
        // Each could cost 0.4 and costs 0.05: only two fit at a time, and all twelve fit in the end.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    try await m.request(worstUSD: 0.4) {
                        #expect(m.heldUSD + m.spentUSD <= 1 + 1e-9)
                        await Task.yield()
                        return ((), costUSD: 0.05)
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(near(m.spentUSD, 0.6) && near(prefs.month, 0.6) && m.heldUSD == 0)
    }

    @Test(.timeLimit(.minutes(1))) func aRequestInsideARequestDoesNotWaitForTheOneItIsIn() async throws {
        let m = try meter(1, prefs), other = try meter(1, prefs)
        try await m.request(worstUSD: 0.6) {
            await #expect(throws: SpendStop.aboveApproved(needed: 0.6, left: 0.4)) { try await m.request(worstUSD: 0.6) { ((), costUSD: 0) } }
            try await m.request(worstUSD: 0.4) { ((), costUSD: 0.1) }                   // there is room for this one
            try await other.request(worstUSD: 1) { ((), costUSD: 0.1) }                 // and another run is another matter
            return ((), costUSD: 0.2)
        }
        #expect(near(m.spentUSD, 0.3) && near(other.spentUSD, 0.1) && near(prefs.month, 0.4))
    }

    @Test(.timeLimit(.minutes(1))) func nothingWaitsForRoomThatCannotCome() async throws {
        let m = try meter(1, prefs), hold = try m.hold(0.3)
        await #expect(throws: SpendStop.aboveApproved(needed: 1.1, left: 0.7)) { _ = try await m.holdWhenRoom(1.1) }
        m.settle(hold, costUSD: 0.3)
        await #expect(throws: SpendStop.self) { _ = try await m.holdWhenRoom(0.8) }
        // The month is taken by another feature, not by this run's own requests.
        let n = try meter(1, SpendingLimits(perMonthUSD: 1.3), prefs), own = try n.hold(0.1)
        prefs.ledger.add(0.9)
        await #expect(throws: SpendStop.self) { _ = try await n.holdWhenRoom(0.2) }
        n.settle(own, costUSD: 0)
    }

    @Test(.timeLimit(.minutes(1))) func aFullMonthDoesNotWaitForARequestOfTheMonthBefore() async throws {
        let m = try meter(2, SpendingLimits(perMonthUSD: 1), prefs), before = Calendar(identifier: .gregorian).date(byAdding: .month, value: -1, to: Date())!
        let hold = try m.hold(0.5, at: before)
        prefs.ledger.add(1)
        await #expect(throws: SpendStop.aboveMonth(needed: 0.4, left: 0, limit: 1)) { _ = try await m.holdWhenRoom(0.4) }
        m.settle(hold, costUSD: 0.1)
    }

    @Test(.timeLimit(.minutes(1))) func aWaitThatTurnsOutHopelessEnds() async throws {
        let m = try meter(1, prefs), hold = try m.hold(0.6)
        let waiter = Task { try await m.holdWhenRoom(0.7) }
        try await Task.sleep(for: .milliseconds(50))
        m.settle(hold, costUSD: 0.6)
        await #expect(throws: SpendStop.self) { _ = try await waiter.value }
    }

    @Test(.timeLimit(.minutes(1))) func aCancelledWaitEndsAndSendsNothing() async throws {
        let m = try meter(1, prefs), hold = try m.hold(0.6)
        let waiter = Task { try await m.request(worstUSD: 0.7) { () -> (Void, costUSD: Double?) in Issue.record("sent"); return ((), nil) } }
        try await Task.sleep(for: .milliseconds(50))
        waiter.cancel()
        await #expect(throws: SpendStop.cancelled) { try await waiter.value }
        m.settle(hold, costUSD: 0.1)
        #expect(m.heldUSD == 0 && m.spentUSD == 0.1)
    }

    /// Hundreds of requests over several runs, with random costs, failures and cancelling: no limit is ever passed, and in the end the runs and the ledger agree.
    @Test(.timeLimit(.minutes(1))) func aBusyMonthStaysInsideEveryLimit() async throws {
        let prefs = prefs, limits = SpendingLimits(perMonthUSD: 3), runs = try (0..<6).map { _ in try meter(1, limits, prefs) }
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<600 {
                let run = runs[i % 6], worst = Double.random(in: 0.01...0.4), end = Int.random(in: 0..<5)
                group.addTask {
                    let one = Task {
                        try await run.request(worstUSD: worst) {
                            #expect((prefs.month ?? 99) <= 3 + 1e-9 && run.spentUSD + run.heldUSD <= 1 + 1e-9)
                            await Task.yield()
                            switch end {
                            case 0: throw Down()
                            case 1: throw NotCharged(Down())
                            case 2: return ((), costUSD: nil)
                            default: return ((), costUSD: worst / Double(end))
                            }
                        }
                    }
                    if i % 3 == 0 { await Task.yield(); one.cancel() }
                    _ = await one.result
                }
            }
        }
        #expect(runs.allSatisfy { $0.heldUSD == 0 })
        #expect(near(prefs.month, runs.reduce(0) { $0 + $1.spentUSD }))
        #expect(prefs.store.object(forKey: prefs.ledger.key(for: Date()) + ".held") == nil)
    }
}
