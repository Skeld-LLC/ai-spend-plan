// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
import AISpendPlan

@Suite struct Amounts {
    func range(_ max: Double?, _ est: Double?, used: Double? = nil, _ limits: SpendingLimits = SpendingLimits(), _ raise: RunLimitRaise = .notOffered) -> Result<AmountRange, AmountProblem> {
        AmountRange.forPlan(maximum: max, estimate: est, monthUsed: used, limits: limits, raise: raise)
    }

    @Test func aPlanWithNoMaximumCannotBeApproved() {
        #expect(range(nil, nil) == .failure(.noMaximum))
        #expect(range(nil, 0.4) == .failure(.noMaximum))
        #expect(range(nil, 0) == .failure(.noMaximum))
        #expect(range(.infinity, 1) == .failure(.noMaximum))
        #expect(range(.nan, 1) == .failure(.noMaximum))
        #expect(range(-1, nil) == .failure(.noMaximum))
    }

    @Test func anEstimateAboveTheMaximumIsRefused() {
        #expect(range(5, 9) == .failure(.estimateDoesNotFit(estimate: 9, maximum: 5)))
        #expect(range(0, 1) == .failure(.estimateDoesNotFit(estimate: 1, maximum: 0)))
        #expect(range(5, .infinity) == .failure(.estimateDoesNotFit(estimate: .infinity, maximum: 5)))
        #expect(range(5, -1) == .failure(.estimateDoesNotFit(estimate: -1, maximum: 5)))
        #expect(!range(5, .nan).isSuccess && range(5, 5).isSuccess)
    }

    @Test func theCeilingIsTheMaximumLoweredByTheTighterLimit() throws {
        #expect(try range(5, 1).get().ceiling == 5)
        let run = try range(5, 1, SpendingLimits(perRunUSD: 2)).get()
        #expect(run.ceiling == 2 && run.limitedBy == .run(2))
        let month = try range(5, 1, used: 9, SpendingLimits(perRunUSD: 2, perMonthUSD: 10)).get()
        #expect(month.ceiling == 1 && month.limitedBy == .month(limit: 10, used: 9))
        #expect(range(5, 1, used: 10, SpendingLimits(perMonthUSD: 10)) == .failure(.limitLeavesNothing(.month(limit: 10, used: 10))))
        #expect(range(5, 1, SpendingLimits(perRunUSD: 0)) == .failure(.limitLeavesNothing(.run(0))))
        #expect(range(5, 1, SpendingLimits(perRunUSD: .nan)) == .failure(.limitLeavesNothing(.run(0))))
    }

    @Test func aMonthThatIsNotKnownLeavesNothingToApprove() throws {
        let month = SpendingLimits(perMonthUSD: 10)
        #expect(range(5, 1, used: nil, month) == .failure(.monthNotKnown(limit: 10)))
        #expect(range(5, 1, used: .nan, month) == .failure(.monthNotKnown(limit: 10)))
        #expect(range(5, 1, used: -3, month) == .failure(.monthNotKnown(limit: 10)))
        #expect(try range(5, 1, used: nil, SpendingLimits(perRunUSD: 2)).get().ceiling == 2)       // no month limit: nothing to know
        #expect(try range(0, 0, used: nil, month).get().isFree)
    }

    @Test func aSliverOfACentLeftIsNothing() throws {
        // Ten times 0.1 is a hair under 1 in a computer's arithmetic. What that "leaves" must not be offered as 0.01.
        let used = (0..<10).reduce(0.0) { sum, _ in sum + 0.1 }, limit = 1.0
        #expect(used < limit)
        #expect(range(5, 1, used: used, SpendingLimits(perMonthUSD: limit)) == .failure(.limitLeavesNothing(.month(limit: limit, used: used))))
        #expect(range(5, 1, used: 9.996, SpendingLimits(perMonthUSD: 10)) == .failure(.limitLeavesNothing(.month(limit: 10, used: 9.996))))
        #expect(range(5, nil, used: 9.996, SpendingLimits(perMonthUSD: 10)) == .failure(.limitLeavesNothing(.month(limit: 10, used: 9.996))))
        // A plan that expects less than the sliver can still run on it.
        let tiny = try range(0.008, 0.001, used: 9.996, SpendingLimits(perMonthUSD: 10)).get()
        #expect(near(tiny.ceiling, 0.004) && tiny.defaultAmount == 0.01)
        #expect(near(try tiny.amount(from: "0.01").get(), 0.004))
    }

    @Test func raisingTheRunLimitIsThePersonsOwnPickForThisRun() throws {
        let limit = SpendingLimits(perRunUSD: 2)
        let r = try range(5, 1, limit, .picked(atLeast: 3)).get()
        #expect(r.ceiling == 5 && r.floor == 3 && r.defaultAmount == 3 && r.limitedBy == nil)
        #expect(range(5, 1, limit, .undecided) == .failure(.choiceNeeded))
        #expect(try range(5, 1, limit, .declined).get() == range(5, 1, limit).get())
        #expect(try range(0, 0, limit, .undecided).get().isFree)
    }

    @Test func aRaiseThatDoesNotFitIsRefusedInsteadOfLowered() throws {
        let limits = SpendingLimits(perRunUSD: 2, perMonthUSD: 10)
        #expect(range(5, 1, used: 9, limits, .picked(atLeast: 3)) == .failure(.raiseDoesNotFit(needed: 3, allowed: 1, by: .month(limit: 10, used: 9))))
        #expect(range(5, 1, SpendingLimits(perRunUSD: 2), .picked(atLeast: 6)) == .failure(.raiseDoesNotFit(needed: 6, allowed: 5, by: nil)))
        #expect(range(5, 1, SpendingLimits(perRunUSD: 2), .picked(atLeast: -1)) == .failure(.raiseDoesNotFit(needed: -1, allowed: 5, by: nil)))
        guard case .failure(.raiseDoesNotFit) = range(5, 1, SpendingLimits(perRunUSD: 2), .picked(atLeast: .nan)) else { Issue.record("a raise to no number"); return }
        #expect(try range(5, 1, used: 7, limits, .picked(atLeast: 3)).get().floor == 3)            // exactly what the month leaves
    }

    @Test func aRaiseNamedInWholeCentsReachesAMaximumThatIsNot() throws {
        let r = try range(3.004, 1, SpendingLimits(perRunUSD: 2), .picked(atLeast: 3.01)).get()
        #expect(r.floor == 3.004 && r.defaultAmount == 3.01)
        #expect(r.amount(from: "3.01") == .success(3.004))
        #expect(r.amount(from: "3") == .failure(.belowRaise(3.004)))
        let small = try range(0.008, 0.001, SpendingLimits(perRunUSD: 0.002), .picked(atLeast: 0.008)).get()
        #expect(small.amount(from: "0.01") == .success(0.008))
    }

    @Test func theControlStartsAtTheEstimateRoundedUpToTheCent() throws {
        #expect(try range(5, 1.234).get().defaultAmount == 1.24)
        #expect(try range(0.008, 0.001).get().defaultAmount == 0.01)
        #expect(try range(5, nil).get().defaultAmount == 5)
        #expect(try range(5, 0).get().defaultAmount == 5)
        #expect(try range(9, 9, SpendingLimits(perRunUSD: 2)).get().defaultAmount == 2)
        #expect(AmountRange.roundedUpToCent(1.0000000001) == 1)
        #expect(AmountRange.roundedUpToCent(0) == 0)
        #expect(AmountRange.roundedUpToCent(.nan) == 0)
    }

    @Test func typedAmountsAreCheckedAgainstTheRange() throws {
        let r = try range(5, 1, SpendingLimits(perRunUSD: 2)).get()
        #expect(r.amount(from: "1.50") == .success(1.5))
        #expect(r.amount(from: "2") == .success(2))
        #expect(r.amount(from: "6") == .failure(.aboveMaximum(5)))
        #expect(r.amount(from: "3") == .failure(.aboveLimit(.run(2), allowed: 2)))
        #expect(r.amount(from: "0") == .failure(.zeroSendsNothing))
        #expect(r.amount(from: "") == .failure(.notAnAmount))
        #expect(r.amount(from: "0,50") == .failure(.notAnAmount))
        #expect(r.validate(-1) == .failure(.zeroSendsNothing))
        #expect(r.validate(.nan) == .failure(.notAnAmount))
        let tiny = try range(0.008, 0.001).get()
        #expect(tiny.amount(from: "0.01") == .success(0.008))
        let raise = try range(5, 1, SpendingLimits(perRunUSD: 2), .picked(atLeast: 3)).get()
        #expect(raise.amount(from: "2.50") == .failure(.belowRaise(3)))
        let free = try range(0, 0).get()
        #expect(free.isFree && free.amount(from: "anything") == .success(0))
    }

    @Test func whateverIsAcceptedStaysInsideEveryLimit() throws {
        // Every mix of a few awkward amounts: an accepted amount is above 0, within the maximum, within the limits that apply, and at least what a raise needs.
        let amounts: [Double] = [0.004, 0.01, 0.3, 1, 2.505, 7], none: [Double?] = [nil]
        for maximum in amounts { for estimate in none + amounts.map(Optional.some) { for run in none + amounts.map(Optional.some) { for month in none + amounts.map(Optional.some) { for used in [0, 0.1 + 0.2, 0.996] {
            for raise in [RunLimitRaise.notOffered, .declined, .picked(atLeast: 0.3), .picked(atLeast: 2.505)] {
                guard case .success(let r) = range(maximum, estimate, used: used, SpendingLimits(perRunUSD: run, perMonthUSD: month), raise) else { continue }
                #expect(r.validate(r.defaultAmount).isSuccess, "the amount the control starts at can be sent")
                for typed in amounts + [r.defaultAmount, r.ceiling, r.floor] {
                    guard case .success(let sent) = r.validate(typed) else { continue }
                    #expect(sent > 0 && sent <= maximum && sent <= typed)
                    if let month { #expect(sent + used <= month + 1e-9) }
                    if case .picked(let needed) = raise { #expect(sent >= min(needed, maximum) - 1e-9) } else if let run { #expect(sent <= run) }
                }
            }
        } } } } }
    }

    @Test func anExtraAmountIsReadAgainstTheLimits() {
        let both = SpendingLimits(perRunUSD: 2, perMonthUSD: 10)
        #expect(ExtraAmount.read(needed: nil, limits: both, monthUsed: 0) == .unknown)
        #expect(ExtraAmount.read(needed: 1, limits: both, monthUsed: 0) == .fits(1))
        #expect(ExtraAmount.read(needed: 3, limits: both, monthUsed: 0) == .aboveRunLimit(needed: 3, limit: 2))
        #expect(ExtraAmount.read(needed: 1.5, limits: both, monthUsed: 9) == .aboveMonthLeft(needed: 1.5, left: 1, limit: 10))
        #expect(ExtraAmount.read(needed: 3, limits: both, monthUsed: 9) == .aboveMonthLeft(needed: 3, left: 1, limit: 10))
        #expect(ExtraAmount.read(needed: 1, limits: both, monthUsed: nil) == .unknown)
        #expect(ExtraAmount.read(needed: 1, limits: both, monthUsed: .nan) == .unknown)
        #expect(ExtraAmount.read(needed: 3, limits: both, monthUsed: nil) == .aboveRunLimit(needed: 3, limit: 2))
        #expect(ExtraAmount.read(needed: 3, limits: SpendingLimits(), monthUsed: nil) == .fits(3))
    }
}
