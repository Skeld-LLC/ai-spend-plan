// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import AISpendPlan

@Suite struct Standing {
    let keys = StandingApproval.Keys(runAmount: "app.standing.run", monthAmount: "app.standing.month")
    let prefs = Prefs()

    @Test func savedLoadedAndRevoked() {
        let d = prefs.store
        #expect(StandingApproval.load(from: d, keys: keys) == nil)
        StandingApproval(perRunUSD: 3, perMonthUSD: 20).save(to: d, keys: keys)
        #expect(StandingApproval.load(from: d, keys: keys) == StandingApproval(perRunUSD: 3, perMonthUSD: 20))
        StandingApproval(perRunUSD: 3).save(to: d, keys: keys)
        #expect(StandingApproval.load(from: d, keys: keys) == StandingApproval(perRunUSD: 3))
        d.set(0, forKey: keys.runAmount)
        #expect(StandingApproval.load(from: d, keys: keys) == nil)
        StandingApproval(perRunUSD: 3).save(to: d, keys: keys)
        StandingApproval.revoke(in: d, keys: keys)
        #expect(StandingApproval.load(from: d, keys: keys) == nil)
    }

    @Test func aSavedApprovalNeverComesBackWider() {
        let d = prefs.store
        for month in [0, -5, Double.nan, .infinity] {
            StandingApproval(perRunUSD: 3, perMonthUSD: month).save(to: d, keys: keys)
            #expect(StandingApproval.load(from: d, keys: keys) == StandingApproval(perRunUSD: 3, perMonthUSD: 0), "\(month)")
        }
        d.set("garbage", forKey: keys.monthAmount)
        let loaded = StandingApproval.load(from: d, keys: keys)
        #expect(loaded == StandingApproval(perRunUSD: 3, perMonthUSD: 0))
        #expect(loaded?.ceiling(estimate: 0.01, maximum: 1, monthUsed: 0) == .failure(.aboveMonth(0)))
        for run in [0, -1, Double.nan, .infinity] {
            StandingApproval(perRunUSD: run).save(to: d, keys: keys)
            #expect(StandingApproval.load(from: d, keys: keys) == nil, "\(run)")
        }
        d.set("garbage", forKey: keys.runAmount)
        #expect(StandingApproval.load(from: d, keys: keys) == nil)
    }

    @Test func whatTheBoxesSay() {
        #expect(StandingApproval.read(runText: " ", monthText: "20") == .revoke)
        #expect(StandingApproval.read(runText: "\n", monthText: "x") == .revoke)
        #expect(StandingApproval.read(runText: "3", monthText: "") == .save(StandingApproval(perRunUSD: 3)))
        #expect(StandingApproval.read(runText: "3", monthText: "20") == .save(StandingApproval(perRunUSD: 3, perMonthUSD: 20)))
        #expect(StandingApproval.read(runText: "0", monthText: "") == .invalid)
        #expect(StandingApproval.read(runText: "$", monthText: "") == .invalid)
        #expect(StandingApproval.read(runText: "0,500", monthText: "") == .invalid)
        #expect(StandingApproval.read(runText: "3", monthText: "0") == .invalid)
        #expect(StandingApproval.read(runText: "3", monthText: "x") == .invalid)
    }

    @Test func narrowingIsNoticed() {
        #expect(StandingApproval.narrowed(fromRun: 3, month: nil, to: nil))
        #expect(StandingApproval.narrowed(fromRun: 3, month: nil, to: StandingApproval(perRunUSD: 2)))
        #expect(StandingApproval.narrowed(fromRun: 3, month: nil, to: StandingApproval(perRunUSD: .nan)))
        #expect(!StandingApproval.narrowed(fromRun: 3, month: nil, to: StandingApproval(perRunUSD: 4)))
        #expect(StandingApproval.narrowed(fromRun: 3, month: nil, to: StandingApproval(perRunUSD: 3, perMonthUSD: 50)))
        #expect(StandingApproval.narrowed(fromRun: 3, month: 20, to: StandingApproval(perRunUSD: 3, perMonthUSD: 10)))
        #expect(!StandingApproval.narrowed(fromRun: 3, month: 20, to: StandingApproval(perRunUSD: 3, perMonthUSD: 30)))
        #expect(!StandingApproval.narrowed(fromRun: 3, month: 20, to: StandingApproval(perRunUSD: 3)))
    }

    @Test func theMoneyCheckOfAPlanThatGoesAheadWithoutAsking() {
        let s = StandingApproval(perRunUSD: 2, perMonthUSD: 10)
        #expect(s.ceiling(estimate: nil, maximum: 1, monthUsed: 0) == .failure(.notStated))
        #expect(s.ceiling(estimate: 1, maximum: nil, monthUsed: 0) == .failure(.notStated))
        #expect(s.ceiling(estimate: 3, maximum: 4, monthUsed: 0) == .failure(.aboveRun(2)))
        #expect(s.ceiling(estimate: 1.5, maximum: 4, monthUsed: 9) == .failure(.aboveMonth(1)))
        #expect(s.ceiling(estimate: 0.5, maximum: 4, monthUsed: 9) == .success(1))
        #expect(s.ceiling(estimate: 0.5, maximum: 1.5, monthUsed: 0) == .success(1.5))
        #expect(StandingApproval(perRunUSD: 2).ceiling(estimate: 0.5, maximum: 4, monthUsed: nil) == .success(2))
        #expect(s.ceiling(estimate: 0, maximum: 0, monthUsed: nil) == .success(0))
    }

    @Test func whatIsNotKnownOrDoesNotAddUpIsNotCovered() {
        let s = StandingApproval(perRunUSD: 2, perMonthUSD: 10)
        #expect(s.ceiling(estimate: 0.5, maximum: 1, monthUsed: nil) == .failure(.monthNotKnown(10)))
        #expect(s.ceiling(estimate: 0.5, maximum: 1, monthUsed: .nan) == .failure(.monthNotKnown(10)))
        #expect(s.ceiling(estimate: 1.5, maximum: 1, monthUsed: 0) == .failure(.estimateDoesNotFit(estimate: 1.5, maximum: 1)))
        #expect(s.ceiling(estimate: 0, maximum: 1, monthUsed: 10) == .failure(.aboveMonth(0)))
        #expect(StandingApproval(perRunUSD: 0).ceiling(estimate: 0, maximum: 1, monthUsed: 0) == .failure(.aboveRun(0)))
        #expect(StandingApproval(perRunUSD: .infinity).ceiling(estimate: 0.5, maximum: 1, monthUsed: 0) == .failure(.aboveRun(0)))
    }

    @Test func aYesMadeFromItKeepsThePersonsLimitsToo() throws {
        let s = StandingApproval(perRunUSD: 2, perMonthUSD: 10), plan = TestPlan(statedEstimateUSD: 0.5, statedMaximumUSD: 4)
        func make(_ limits: SpendingLimits, used: Double? = 0, _ standing: StandingApproval? = nil) -> Result<Double, StandingApproval.Problem> {
            Result { () throws(StandingApproval.Problem) in try PlanApproval(plan: plan, standing: standing ?? s, limits: limits, monthUsed: used).ceilingUSD }
        }
        #expect(make(SpendingLimits()) == .success(2))
        #expect(make(SpendingLimits(perRunUSD: 1)) == .success(1))
        #expect(make(SpendingLimits(perMonthUSD: 5), used: 4) == .success(1))
        #expect(make(SpendingLimits(perRunUSD: 0.4)) == .failure(.limits(.aboveLimit(.run(0.4), allowed: 0.4))))
        #expect(make(SpendingLimits(perRunUSD: 0)) == .failure(.limits(.limitLeavesNothing(.run(0)))))
        #expect(make(SpendingLimits(perMonthUSD: 5), used: nil, StandingApproval(perRunUSD: 2)) == .failure(.limits(.monthNotKnown(limit: 5))))
        #expect(make(SpendingLimits(), used: 9.8) == .failure(.aboveMonth(10 - 9.8)))
    }

    func yes(_ s: StandingApproval, used: Double? = nil, _ plan: TestPlan = TestPlan(statedEstimateUSD: 1, statedMaximumUSD: 2)) throws -> PlanApproval<TestPlan> {
        try PlanApproval(plan: plan, standing: s, limits: SpendingLimits(), monthUsed: used)
    }

    @Test func itsMonthAmountHoldsForRunsThatStartTogether() throws {
        let s = StandingApproval(perRunUSD: 2, perMonthUSD: 10)
        prefs.ledger.correct(to: 8)
        let four = try (0..<4).map { _ in try yes(s, used: prefs.month) }, runs = try four.map { try $0.start(standing: s, prefs) }
        #expect(runs.filter { (try? $0.hold(2)) != nil }.count == 1)
        #expect(prefs.month == 10)
        #expect(problem { () throws(SpendStop) in _ = try runs[3].hold(1) } == .aboveMonth(needed: 1, left: 0, limit: 10))
        // The lower of the two months is the one that holds.
        let fresh = Prefs(), run = try yes(s, used: 0).start(limits: SpendingLimits(perMonthUSD: 1.5), standing: s, fresh)
        #expect(problem { () throws(SpendStop) in _ = try run.hold(2) } == .aboveMonth(needed: 2, left: 1.5, limit: 1.5))
    }

    @Test func oneTakenBackOrLoweredAfterTheYesCounts() throws {
        let s = StandingApproval(perRunUSD: 2), approval = try yes(s)
        func refused(_ now: StandingApproval?) -> RunRefusal? { problem { () throws(RunRefusal) in _ = try approval.start(standing: now, prefs) } }
        #expect(approval.isStanding)
        #expect(refused(nil) == .standingWithdrawn)
        #expect(refused(StandingApproval(perRunUSD: 0)) == .standingDoesNotCover(.aboveRun(0)))
        #expect(refused(StandingApproval(perRunUSD: 0.5)) == .standingDoesNotCover(.aboveRun(0.5)))
        prefs.ledger.add(9.5)
        #expect(refused(StandingApproval(perRunUSD: 2, perMonthUSD: 10)) == .standingDoesNotCover(.aboveMonth(0.5)))
        #expect(!approval.isUsed)
        #expect(try approval.start(standing: StandingApproval(perRunUSD: 1.25), prefs).ceilingUSD == 1.25)
        #expect(try yes(s).start(standing: StandingApproval(perRunUSD: 50), prefs).ceilingUSD == 2)      // a wider one now does not widen a yes given before
    }
}
