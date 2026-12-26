// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// The person's own standing approval: up to this much a run, and optionally up to this much a month, without being asked each time. It is theirs alone: nothing in an app
/// makes one, widens one or renews one. Absent means none.
public struct StandingApproval: Sendable, Equatable {
    public var perRunUSD: Double
    /// nil when they set no month amount. 0 allows nothing that costs money.
    public var perMonthUSD: Double?
    public init(perRunUSD: Double, perMonthUSD: Double? = nil) { self.perRunUSD = perRunUSD; self.perMonthUSD = perMonthUSD }

    /// Where the app keeps the two amounts. Its own type with its own labels, and the app's own names: a limit's keys do not fit here.
    public struct Keys: Sendable, Equatable {
        public let runAmount: String
        public let monthAmount: String
        public init(runAmount: String, monthAmount: String) { self.runAmount = runAmount; self.monthAmount = monthAmount }
    }

    /// nil when there is none: no run amount saved, or one that is not above zero. A saved month amount that is not above zero, or cannot be read, is 0 and allows nothing: it is never read as
    /// "no month amount", which would be a wider approval than the person gave.
    public static func load(from defaults: UserDefaults, keys: Keys) -> StandingApproval? {
        guard case .amount(let run) = StoredAmount(defaults.object(forKey: keys.runAmount)), run > 0 else { return nil }
        return StandingApproval(perRunUSD: run, perMonthUSD: StoredAmount(defaults.object(forKey: keys.monthAmount)).limit)
    }

    public func save(to defaults: UserDefaults, keys: Keys) {
        // The month first, so there is never a moment when a run amount stands without the cap that goes with it.
        if let perMonthUSD { defaults.set(usableCap(perMonthUSD), forKey: keys.monthAmount) }
        defaults.set(usableCap(perRunUSD), forKey: keys.runAmount)
        if perMonthUSD == nil { defaults.removeObject(forKey: keys.monthAmount) }
    }

    /// Takes the standing approval back: the next plan is asked like any other.
    public static func revoke(in defaults: UserDefaults, keys: Keys) {
        defaults.removeObject(forKey: keys.runAmount); defaults.removeObject(forKey: keys.monthAmount)
    }

    /// True when `now` allows less than an approval given earlier (`givenRun`, `givenMonth`): none any more, a lower run amount, a lower or newly set month amount.
    /// Whatever holds the larger approval must not be left to use it.
    public static func narrowed(fromRun givenRun: Double, month givenMonth: Double?, to now: StandingApproval?) -> Bool {
        guard let now else { return true }
        if !fits(givenRun, in: usableCap(now.perRunUSD)) { return true }
        if let month = now.perMonthUSD { return givenMonth.map { !fits($0, in: usableCap(month)) } ?? true }
        return false
    }

    /// What two boxes (run, month) say, as typed: nothing typed in the run box is a revoke whatever the month box holds (a month amount cannot stand alone); a valid run amount
    /// above zero, with an optional valid month amount above zero, is an approval to save; anything else is not valid and changes nothing.
    public enum Typed: Equatable, Sendable { case revoke, save(StandingApproval), invalid }
    public static func read(runText: String, monthText: String) -> Typed {
        let run = SpendingLimits.parse(runText), month = SpendingLimits.parse(monthText)
        if run.isValid, run.value == nil { return .revoke }
        guard run.isValid, month.isValid, let amount = run.value, amount > 0, (month.value ?? 1) > 0 else { return .invalid }
        return .save(StandingApproval(perRunUSD: amount, perMonthUSD: month.value))
    }

    public enum Problem: Error, Sendable, Equatable {
        /// No estimate or no stated maximum.
        case notStated
        /// The plan expects to cost more than the most it says it could: one of the two is wrong.
        case estimateDoesNotFit(estimate: Double, maximum: Double)
        /// The estimate is above the run amount (the amount is given).
        case aboveRun(Double)
        /// The estimate is above what is left of the month amount (what is left is given), or nothing is left.
        case aboveMonth(Double)
        /// There is a month amount and what was spent this month is not known.
        case monthNotKnown(Double)
        /// It fits the standing approval, and not the person's spending limits (`PlanApproval(plan:standing:limits:monthUsed:)`).
        case limits(AmountProblem)
    }

    /// The money check of a plan that would go ahead under this approval without asking: it must state an estimate and a most it could cost, and the estimate must be inside the
    /// run amount and what is left of the month amount. The success is the most the run may spend: the plan's maximum lowered by the run amount and what is left of the month.
    /// An app adds its own checks (which service, which address) before this; the person's spending limits still hold, and `PlanApproval` checks both.
    public func ceiling(estimate: Double?, maximum: Double?, monthUsed: Double?) -> Result<Double, Problem> {
        guard let estimate, estimate.isFinite, estimate >= 0, let maximum, maximum.isFinite, maximum >= 0 else { return .failure(.notStated) }
        if !fits(estimate, in: maximum) { return .failure(.estimateDoesNotFit(estimate: estimate, maximum: maximum)) }
        if maximum == 0 { return .success(0) }
        let run = usableCap(perRunUSD)
        if run == 0 || !fits(estimate, in: run) { return .failure(.aboveRun(run)) }
        guard let perMonthUSD else { return .success(min(maximum, run)) }
        guard let used = knownSpend(monthUsed) else { return .failure(.monthNotKnown(usableCap(perMonthUSD))) }
        let left = max(0, usableCap(perMonthUSD) - used)
        if left <= moneyTolerance || !fits(estimate, in: left) { return .failure(.aboveMonth(left)) }
        return .success(min(maximum, run, left))
    }
}
