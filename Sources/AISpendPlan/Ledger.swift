// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// What paid runs have cost this calendar month, in dollars, in the app's preferences (an estimate from the provider's token counts at the dated prices, never the invoice). It is kept only so a
/// monthly limit can be honored, so every paid feature that shares a limit must share one ledger.
///
/// A `RunMeter` keeps it by itself: each request is counted at the most it could cost before it goes out, and put right when the answer arrives. An app that does its own metering calls
/// `add` after every answer, not once at the end, so a run that is stopped or quit is counted too.
///
/// Every change is one step for the whole app, so two runs that write at the same moment both count. Nothing is locked while the preferences are written: code that hears of the change
/// (`UserDefaults.didChangeNotification`) may use the ledger, on any thread. Another program is something it cannot know of: a helper that spends reports to the app instead of writing here.
///
/// Make one wherever it is needed. Ledgers with the same prefix and suite are the same ledger.
public struct MonthlySpendLedger: @unchecked Sendable {          // UserDefaults may be used from any thread
    /// The app's name for the figure: the key is `<prefix>.<yyyy>-<mm>`, and the same with `.held` for money set aside.
    public let keyPrefix: String
    let defaults: UserDefaults

    /// `suiteName` is the preferences suite the figure is kept in, such as an app group's, and nil for the app's own preferences.
    public init(keyPrefix: String, suiteName: String? = nil) { self.init(keyPrefix: keyPrefix, defaults: Self.preferences(suiteName)) }

    /// For tests. A change that is not saved yet is known by its `UserDefaults` object, so two objects for one suite would not see each other's changes in time.
    init(keyPrefix: String, defaults: UserDefaults) { self.keyPrefix = keyPrefix; self.defaults = defaults }

    /// One object for each suite, for as long as the app runs.
    private static func preferences(_ suiteName: String?) -> UserDefaults {
        guard let suiteName else { return .standard }
        return lock.withLock {
            // There is no suite with the app's own identifier: those are its own preferences.
            let store = suites[suiteName] ?? UserDefaults(suiteName: suiteName) ?? .standard
            suites[suiteName] = store
            return store
        }
    }
    nonisolated(unsafe) private static var suites: [String: UserDefaults] = [:]

    public func key(for date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return keyPrefix + String(format: ".%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// This month's figure: what was spent and what is set aside for requests that are out. 0 when there is nothing yet, and nil when what is saved cannot be read as amounts. nil is "not known",
    /// never 0: with a monthly limit set, the rules refuse it.
    public func spent(thisMonthAt now: Date = Date()) -> Double? { change(key(for: now)) { $0.total } }

    /// Adds `usd` to the month of `now`. Nothing that is not a positive, finite amount is added. False when the saved figure cannot be read: it is left as it is, because writing a new one
    /// over it would make a month that is not known look nearly unspent (`correct` puts it right).
    @discardableResult public func add(_ usd: Double, at now: Date = Date()) -> Bool {
        let key = key(for: now)
        defer { write(key) }
        return change(key) { month in
            guard month.total != nil else { return false }
            if usd.isFinite { month.count(usd) }
            return true
        }
    }

    /// Sets what was spent this month to what the person (or the provider's own page) says it is: the way out when the figure cannot be read or is wrong. Requests that are out now stay counted
    /// on top of it; ones left over from a time the app quit are taken to be in the new figure. Nothing below 0, and nothing that is not a number, is saved.
    public func correct(to usd: Double, at now: Date = Date()) {
        guard let usd = knownSpend(usd) else { return }
        let key = key(for: now)
        change(key) { $0 = Month(spent: .amount(usd), held: ($0.held ?? [:]).filter { $0.key.hasPrefix(Self.launch) }) }
        write(key)
    }

    // MARK: Money set aside, for a RunMeter. These change the figure in memory; the meter calls `write` when it has let go of its own lock.

    enum HoldProblem { case notKnown, over(used: Double) }

    /// Sets `usd` aside in the month if `limitUSD` has room for it, or says why not. The check and the change are one step, so two runs cannot both take the last of the month. With no limit
    /// there is always room.
    func hold(_ usd: Double, id: UUID, limitUSD: Double?, key: String) -> HoldProblem? {
        change(key) { month in
            if let limitUSD {
                guard let used = month.total else { return .notKnown }
                if !fits(used + usd, in: limitUSD) { return .over(used: used) }
            }
            month.held?[Self.launch + id.uuidString] = usd
            return nil
        }
    }

    /// Replaces a hold with what the request really cost (0 when it was never sent), in the month it was made in.
    func settle(_ id: UUID, costUSD: Double, key: String) {
        change(key) { $0.held?[Self.launch + id.uuidString] = nil; $0.count(costUSD) }
    }

    // MARK: Inside

    /// Tells the holds of this launch, which will still be settled, from ones an earlier launch left behind.
    private static let launch = UUID().uuidString + "/"

    struct Month: Equatable {
        var spent: StoredAmount
        /// nil when what is saved cannot be read.
        var held: [String: Double]?

        var total: Double? {
            guard let held, spent != .unreadable else { return nil }
            return held.values.reduce(spent.limit ?? 0, +)
        }
        /// Adds what was really spent. A figure that cannot be read stays as it is.
        mutating func count(_ usd: Double) { if usd > 0, spent != .unreadable { spent = .amount((spent.limit ?? 0) + usd) } }
    }

    /// A month that has changed and is not in the preferences yet. Reading goes here first, so the preferences can be written with nothing locked.
    private struct Unwritten { var month: Month; var saved: Month; var changes = 0; var isWriting = false }
    private struct Slot: Hashable { let store: ObjectIdentifier; let key: String }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var unwritten: [Slot: Unwritten] = [:]
    private func slot(_ key: String) -> Slot { Slot(store: ObjectIdentifier(defaults), key: key) }
    private func heldKey(_ key: String) -> String { key + ".held" }

    @discardableResult private func change<T>(_ key: String, _ body: (inout Month) -> T) -> T {
        Self.lock.withLock {
            let waiting = Self.unwritten[slot(key)], saved = waiting?.saved ?? read(key)
            var entry = waiting ?? Unwritten(month: saved, saved: saved)
            let before = entry.month
            defer { if entry.month != before { entry.changes += 1; Self.unwritten[slot(key)] = entry } }
            return body(&entry.month)
        }
    }

    /// Brings the preferences up to date. When another thread is already writing this month, that thread writes the newest figure too, and this one does not wait for it.
    func write(_ key: String) {
        var next = Self.lock.withLock { () -> Unwritten? in
            guard var entry = Self.unwritten[slot(key)], !entry.isWriting else { return nil }
            entry.isWriting = true
            Self.unwritten[slot(key)] = entry
            return entry
        }
        while let entry = next {
            save(entry.month, over: entry.saved, key)
            next = Self.lock.withLock {
                guard var newer = Self.unwritten[slot(key)], newer.changes != entry.changes else { Self.unwritten[slot(key)] = nil; return nil }
                newer.saved = entry.month
                Self.unwritten[slot(key)] = newer
                return newer
            }
        }
    }

    private func read(_ key: String) -> Month {
        var held: [String: Double]? = [:]
        if let saved = defaults.object(forKey: heldKey(key)) {
            held = (saved as? [String: Any]).flatMap { all in
                let amounts = all.compactMapValues { if case .amount(let usd) = StoredAmount($0) { usd } else { nil } }
                return amounts.count == all.count ? amounts : nil
            }
        }
        return Month(spent: StoredAmount(defaults.object(forKey: key)), held: held)
    }

    /// What was spent goes first, so if the app ends between the two a request is counted twice and not lost.
    private func save(_ month: Month, over saved: Month, _ key: String) {
        if month.spent != saved.spent, case .amount(let usd) = month.spent { defaults.set(usd, forKey: key) }
        if month.held != saved.held, let held = month.held {
            if held.isEmpty { defaults.removeObject(forKey: heldKey(key)) } else { defaults.set(held, forKey: heldKey(key)) }
        }
    }
}
