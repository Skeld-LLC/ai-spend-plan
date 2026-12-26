// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// The person's own spending limits for paid AI work. A preference, never a number in the code: with nothing set there is no limit.
/// Every paid run still shows its estimate and its most first and waits for the person's yes.
public struct SpendingLimits: Sendable, Equatable {
    public var perRunUSD: Double?
    public var perMonthUSD: Double?
    public init(perRunUSD: Double? = nil, perMonthUSD: Double? = nil) { self.perRunUSD = perRunUSD; self.perMonthUSD = perMonthUSD }

    /// Where the app keeps the two limits in its preferences. The names are the app's. A standing approval has its own `StandingApproval.Keys`, with other labels, so "never more than this"
    /// cannot be read back as "go ahead up to this".
    public struct Keys: Sendable, Equatable {
        public let runLimit: String
        public let monthLimit: String
        public init(runLimit: String, monthLimit: String) { self.runLimit = runLimit; self.monthLimit = monthLimit }
    }

    /// The saved limits. One that is saved but cannot be read as an amount is a limit of 0, never "no limit": nothing goes past it until the person sets it again.
    public static func load(from defaults: UserDefaults, keys: Keys) -> SpendingLimits {
        SpendingLimits(perRunUSD: StoredAmount(defaults.object(forKey: keys.runLimit)).limit, perMonthUSD: StoredAmount(defaults.object(forKey: keys.monthLimit)).limit)
    }

    public func save(to defaults: UserDefaults, keys: Keys) {
        for (key, value) in [(keys.runLimit, perRunUSD), (keys.monthLimit, perMonthUSD)] {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }

    /// Text typed in a dollars box: empty means no limit; a plain number of dollars means that amount; anything else is not an amount (nil, and `isValid` says false).
    ///
    /// Plain means digits, with a dollar sign in front or not and cents after a point or not ("4", "$4.50", ".50"). A comma is accepted only as a thousands separator ("1,250.50"), and never
    /// after a leading zero: "0,50", "2,5" and "0,500" are cents in another country and would read as a hundred or a thousand times too much, so the person is told to type them with a point.
    /// A dollar sign alone is not "no limit", and "1e3" and "0x10" are not amounts a person types.
    public static func parse(_ text: String) -> (value: Double?, isValid: Bool) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { return (nil, true) }
        guard let match = typed.wholeMatch(of: /\$?((?:[0-9]+|[1-9][0-9]{0,2}(?:,[0-9]{3})+)(?:\.[0-9]*)?|\.[0-9]+)/),
              let value = Double(match.1.replacing(",", with: "")), value.isFinite else { return (nil, false) }
        return (value, true)
    }

    /// Which of the limits the most a plan could cost reaches, for the plan to say so before the person says yes. `monthSpentUSD` nil means this month's spending is not known.
    public func reached(byMaximum maximum: Double, monthSpentUSD: Double?) -> [LimitReached] {
        var out: [LimitReached] = []
        if let run = runCap, !fits(maximum, in: run) { out.append(.run(limit: run)) }
        if let month = monthCap {
            if let spent = knownSpend(monthSpentUSD) {
                if !fits(spent + maximum, in: month) { out.append(.month(limit: month, left: max(0, month - spent))) }
            } else {
                out.append(.monthNotKnown(limit: month))
            }
        }
        return out
    }

    /// The limits as the rules use them: one that is not an amount (below 0, or not a number) allows nothing.
    var runCap: Double? { perRunUSD.map(usableCap) }
    var monthCap: Double? { perMonthUSD.map(usableCap) }
}

/// A limit the most a plan could cost goes past: the run stops at it and keeps what it has.
public enum LimitReached: Sendable, Equatable {
    case run(limit: Double)
    /// `left` is what the month's limit leaves after what was spent this month.
    case month(limit: Double, left: Double)
    /// There is a limit for the month and what was spent this month is not known, so nobody can say what is left.
    case monthNotKnown(limit: Double)
}

// MARK: Shared by the rules

/// Dollars are added up as `Double`, so two amounts this close are the same amount.
let moneyTolerance = 1e-9

/// True when `amount` is within `room`. Something that is not a number never fits.
func fits(_ amount: Double, in room: Double) -> Bool { amount <= room + moneyTolerance }

func usableCap(_ limit: Double) -> Double { limit.isFinite && limit > 0 ? limit : 0 }

/// What was spent this month, or nil when it is not known: nobody said, or what was said is not an amount.
func knownSpend(_ usd: Double?) -> Double? { usd.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }

/// An amount of dollars as it is found in the app's preferences.
enum StoredAmount: Equatable {
    case absent, amount(Double)
    /// Something is saved, and it is not an amount.
    case unreadable

    init(_ object: Any?) {
        guard let object else { self = .absent; return }
        let number = (object as? Double) ?? (object as? NSNumber)?.doubleValue ?? (object as? String).flatMap { SpendingLimits.parse($0).value }
        self = knownSpend(number).map(StoredAmount.amount) ?? .unreadable
    }

    var limit: Double? {
        switch self {
        case .absent: return nil
        case .amount(let usd): return usd
        case .unreadable: return 0
        }
    }
}
