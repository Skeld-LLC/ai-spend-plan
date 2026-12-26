// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// The amounts a person may approve for a plan. Pure, so every rule is a test.
///
/// An approval is a ceiling in dollars:
///  - a plan that does not state the most it could cost cannot be approved, and neither can one whose estimate is above that most;
///  - the amount approved is never more than the plan's most, and never above the person's own limit for a run or what is left of their month, unless the person themselves picked the plan's
///    own choice to raise this one run's limit (it never changes their settings, and the month's limit still holds);
///  - with a limit for the month, a month whose spending is not known leaves nothing to approve: "not known" is never read as 0;
///  - the amount control starts at the plan's estimate, rounded up to the next cent, never above the ceiling or below the floor;
///  - a plan whose most is 0 is free: nothing to approve in dollars, and the amount is 0.
public struct AmountRange: Sendable, Equatable {
    /// The most the plan says it could cost.
    public let maximum: Double
    public let estimate: Double?
    /// The largest amount the person may approve: the maximum, lowered by their own run limit (unless they chose to raise it for this run) and by what is left of their month.
    public let ceiling: Double
    /// The smallest amount the person's own choice allows: what "raise this run's limit" needs, in whole cents, else 0.
    public let floor: Double
    /// Where the amount control starts.
    public let defaultAmount: Double
    /// The ceiling was lowered by the person's own limit, and which one.
    public let limitedBy: Limit?
    public var isFree: Bool { maximum <= 0 }
    public enum Limit: Sendable, Equatable { case run(Double), month(limit: Double, used: Double) }

    /// What the person may approve for a plan that states `maximum`, with `monthUsed` already spent this month (nil: not known), under their own `limits`.
    public static func forPlan(maximum: Double?, estimate: Double?, monthUsed: Double?, limits: SpendingLimits, raise: RunLimitRaise = .notOffered) -> Result<AmountRange, AmountProblem> {
        guard let maximum, maximum.isFinite, maximum >= 0 else { return .failure(.noMaximum) }
        if let estimate, !(estimate >= 0 && fits(estimate, in: maximum)) { return .failure(.estimateDoesNotFit(estimate: estimate, maximum: maximum)) }
        if maximum == 0 { return .success(AmountRange(maximum: 0, estimate: estimate, ceiling: 0, floor: 0, defaultAmount: 0, limitedBy: nil)) }
        if raise == .undecided { return .failure(.choiceNeeded) }

        var ceiling = maximum
        var limitedBy: Limit?
        if let run = limits.runCap, !raise.isPicked, !fits(ceiling, in: run) { ceiling = run; limitedBy = .run(run) }
        if let month = limits.monthCap {
            guard let used = knownSpend(monthUsed) else { return .failure(.monthNotKnown(limit: month)) }
            let left = max(0, month - used)
            if !fits(ceiling, in: left) { ceiling = left; limitedBy = .month(limit: month, used: used) }
        }
        // Less than a cent that does not even hold the estimate is nothing: offering "0.01" for it would send a run that stops at once.
        if let limitedBy, ceiling <= moneyTolerance || (ceiling < 0.01 - moneyTolerance && !fits(estimate ?? maximum, in: ceiling)) { return .failure(.limitLeavesNothing(limitedBy)) }

        var floor = 0.0
        if case .picked(let needed) = raise {
            // An app names the amount in whole cents, so it may be the next cent over a maximum that is not. A limit gets no such room: the person set it.
            let room = limitedBy == nil ? roundedUpToCent(ceiling) : ceiling
            guard needed >= 0, fits(needed, in: room) else { return .failure(.raiseDoesNotFit(needed: needed, allowed: ceiling, by: limitedBy)) }
            floor = min(roundedUpToCent(needed), ceiling)
        }
        // The control is typed in dollars and cents, so it starts at the estimate ROUNDED UP to the next cent (never below it, never 0 for a plan that costs money) and never above the
        // ceiling's own next cent. What is sent is capped at the ceiling itself (`validate`), so a sub-cent plan sends exactly its maximum.
        let basis = estimate.flatMap { $0 > 0 ? $0 : nil } ?? maximum
        let start = min(max(roundedUpToCent(basis), roundedUpToCent(floor)), roundedUpToCent(ceiling))
        return .success(AmountRange(maximum: maximum, estimate: estimate, ceiling: ceiling, floor: floor, defaultAmount: start, limitedBy: limitedBy))
    }

    /// The amount to send for `text` typed in the control, or the reason it cannot be sent. A free plan sends 0 and is a yes.
    public func amount(from text: String) -> Result<Double, AmountProblem> {
        if isFree { return .success(0) }
        let parsed = SpendingLimits.parse(text)
        guard parsed.isValid, let value = parsed.value else { return .failure(.notAnAmount) }
        return validate(value)
    }

    /// `value` if the person may approve it, never more than the ceiling itself, or the reason they may not.
    public func validate(_ value: Double) -> Result<Double, AmountProblem> {
        if isFree { return .success(0) }
        guard value.isFinite else { return .failure(.notAnAmount) }
        // A typed amount is in whole cents, so it may be the next cent over a maximum or a limit that is not (0.01 for 0.008); what is returned is never more than the ceiling itself.
        if !fits(value, in: Self.roundedUpToCent(maximum)) { return .failure(.aboveMaximum(maximum)) }
        if let limitedBy, !fits(value, in: Self.roundedUpToCent(ceiling)) { return .failure(.aboveLimit(limitedBy, allowed: ceiling)) }
        if value <= 0 { return .failure(.zeroSendsNothing) }
        if !fits(floor, in: value) { return .failure(.belowRaise(floor)) }
        return .success(min(value, ceiling))
    }

    /// The next cent at or above `x` (a few billionths over a cent is not another cent). Amounts are typed in cents, so a maximum of 0.008 is "0.01" to the person.
    public static func roundedUpToCent(_ x: Double) -> Double {
        guard x.isFinite, x > 0 else { return 0 }
        return max(0.01, (x * 100 - 1e-7).rounded(.up) / 100)
    }
}

/// A plan that does not fit the person's limit for one run may offer to raise it for that run alone. Only the person picks it.
public enum RunLimitRaise: Sendable, Equatable {
    /// The plan has no such choice.
    case notOffered
    /// It has, and the person has not picked anything yet: there is no amount to approve until they do.
    case undecided
    /// The person kept their limit.
    case declined
    /// The person raised it for this run, which needs at least this much.
    case picked(atLeast: Double)

    var isPicked: Bool { if case .picked = self { return true }; return false }
}

/// Why a plan, or an amount for it, cannot be approved.
public enum AmountProblem: Error, Sendable, Equatable {
    /// The plan does not state the most it could cost.
    case noMaximum
    /// The plan expects to cost more than the most it says it could, or its estimate is not an amount: one of the two is wrong.
    case estimateDoesNotFit(estimate: Double, maximum: Double)
    /// There is a limit for the month and what was spent this month is not known.
    case monthNotKnown(limit: Double)
    /// The person's own limit leaves nothing to approve (the month is used up, or the run limit is 0).
    case limitLeavesNothing(Limit)
    /// Raising this run's limit needs more than can be approved: more than is left of the month (`by`), or more than the plan's own most (`by` nil).
    case raiseDoesNotFit(needed: Double, allowed: Double, by: Limit?)
    /// The text is not an amount of dollars.
    case notAnAmount
    /// An amount above the plan's most it could cost.
    case aboveMaximum(Double)
    /// An amount above the person's own limit (run or month).
    case aboveLimit(Limit, allowed: Double)
    /// Raising this run's limit needs at least this amount.
    case belowRaise(Double)
    /// 0 on a plan that costs money sends nothing: it is the same as Cancel.
    case zeroSendsNothing
    /// The plan offers to raise the run limit and the person has not picked yet (`RunLimitRaise.undecided`).
    case choiceNeeded
    public typealias Limit = AmountRange.Limit
}

/// An extra amount someone else named (to finish what a limited run left out), read against the person's own limits. It is stated, never sent by itself.
public enum ExtraAmount: Sendable, Equatable {
    /// No amount was named (none left, or it could not be said).
    case unknown
    /// Approving this much stays inside the person's limits.
    case fits(Double)
    /// More than the person's own limit for one run.
    case aboveRunLimit(needed: Double, limit: Double)
    /// More than is left of the person's own limit for the month.
    case aboveMonthLeft(needed: Double, left: Double, limit: Double)

    /// `monthUsed` nil means the month's use is not known: then nothing is said about the month (`unknown`) unless the amount is already above the run limit, which holds whatever the month holds.
    public static func read(needed: Double?, limits: SpendingLimits, monthUsed: Double?) -> ExtraAmount {
        guard let needed, needed.isFinite, needed > 0 else { return .unknown }
        let overRun = limits.runCap.flatMap { AISpendPlan.fits(needed, in: $0) ? nil : $0 }
        guard let month = limits.monthCap else { return overRun.map { .aboveRunLimit(needed: needed, limit: $0) } ?? .fits(needed) }
        guard let used = knownSpend(monthUsed) else { return overRun.map { .aboveRunLimit(needed: needed, limit: $0) } ?? .unknown }
        let left = max(0, month - used)
        // The tighter of the two is the one that binds.
        if let overRun, overRun <= left { return .aboveRunLimit(needed: needed, limit: overRun) }
        if !AISpendPlan.fits(needed, in: left) { return .aboveMonthLeft(needed: needed, left: left, limit: month) }
        return overRun.map { .aboveRunLimit(needed: needed, limit: $0) } ?? .fits(needed)
    }
}
