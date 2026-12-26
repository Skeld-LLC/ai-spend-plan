// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
import AISpendPlan

@Suite struct Approvals {
    let none = SpendingLimits()
    let prefs = Prefs()

    func yes(_ plan: TestPlan = TestPlan(), _ amount: ApprovedAmount = .planMaximum, _ limits: SpendingLimits = SpendingLimits(), _ raise: RunLimitRaise = .notOffered) throws(AmountProblem) -> PlanApproval<TestPlan> {
        try PlanApproval(plan: plan, amount: amount, limits: limits, monthUsed: nil, raise: raise)
    }

    @Test func aRunStartsOnlyForWhatThePersonSaw() throws {
        let approval = try yes()
        func start(_ text: String = "the text", to destination: String = "Provider", model: String = "a-model") -> RunRefusal? {
            problem { () throws(RunRefusal) in _ = try approval.startRun(sending: text, to: destination, model: model, limits: none, ledger: prefs.ledger) }
        }
        #expect(start("the text ") == .planChanged)
        #expect(start(to: "Another") == .planChanged)
        #expect(start(model: "a-dearer-model") == .planChanged)
        #expect(!approval.isUsed, "a run that is refused does not use the yes up")
        #expect(start() == nil && approval.isUsed)
        let blank = try yes(TestPlan(digest: ""))
        #expect(problem { () throws(RunRefusal) in _ = try blank.startRun(sending: "", to: "Provider", model: "a-model", limits: none, ledger: prefs.ledger) } == .planChanged)
    }

    @Test func aPlanMaySendSomethingOtherThanText() throws {
        let recording = Data([0, 1, 2, 255]), approval = try yes(TestPlan(digest: PlanDigest.of(recording)))
        #expect(problem { () throws(RunRefusal) in _ = try approval.startRun(sending: Data([0, 1]), to: "Provider", model: "a-model", limits: none, ledger: prefs.ledger) } == .planChanged)
        #expect(try approval.startRun(sending: recording, to: "Provider", model: "a-model", limits: none, ledger: prefs.ledger).ceilingUSD == 0.5)
        #expect(PlanDigest.of("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" && PlanDigest.of(Data()) == PlanDigest.of(""))
    }

    @Test func itCarriesTheAmountAndTheAmountIsChecked() throws {
        #expect(try yes().ceilingUSD == 0.5)
        #expect(try yes(TestPlan(), .upTo(0.2)).ceilingUSD == 0.2)
        #expect(try yes(TestPlan(), .planMaximum, SpendingLimits(perRunUSD: 0.3)).ceilingUSD == 0.3)
        func refused(_ plan: TestPlan = TestPlan(), _ amount: ApprovedAmount = .planMaximum, _ limits: SpendingLimits = SpendingLimits(), _ raise: RunLimitRaise = .notOffered) -> AmountProblem? {
            problem { () throws(AmountProblem) in _ = try yes(plan, amount, limits, raise) }
        }
        #expect(refused(TestPlan(), .upTo(0.6)) == .aboveMaximum(0.5))
        #expect(refused(TestPlan(), .upTo(0)) == .zeroSendsNothing)
        #expect(refused(TestPlan(), .upTo(0.4), SpendingLimits(perRunUSD: 0.3)) == .aboveLimit(.run(0.3), allowed: 0.3))
        #expect(refused(TestPlan(statedMaximumUSD: nil)) == .noMaximum)
        #expect(refused(TestPlan(), .planMaximum, SpendingLimits(perMonthUSD: 5)) == .monthNotKnown(limit: 5))
        #expect(refused(TestPlan(), .planMaximum, SpendingLimits(perRunUSD: 0.3), .undecided) == .choiceNeeded)
        #expect(refused(TestPlan(), .upTo(0.35), SpendingLimits(perRunUSD: 0.3), .picked(atLeast: 0.4)) == .belowRaise(0.4))
    }

    @Test func aYesStartsOneRun() throws {
        let approval = try yes(), copy = approval
        #expect(!approval.isUsed && !approval.isStanding)
        #expect(try approval.start(prefs).ceilingUSD == 0.5)
        #expect(approval.isUsed && copy.isUsed)
        #expect(problem { () throws(RunRefusal) in _ = try copy.start(prefs) } == .alreadyUsed)
    }

    @Test func oneYesPressedTwiceAtOnceStartsOneRun() async throws {
        let approval = try yes(), prefs = prefs
        let started = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<50 { group.addTask { (try? approval.start(prefs)) != nil } }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(started == 1)
    }

    @Test func aRunLimitLoweredSinceTheYesHoldsUnlessItWasRaisedForThisRun() throws {
        let lower = SpendingLimits(perRunUSD: 0.2)
        #expect(try yes().start(limits: lower, prefs).ceilingUSD == 0.2)
        let raised = try yes(TestPlan(), .planMaximum, lower, .picked(atLeast: 0.4))
        #expect(raised.raisedRunLimit)
        #expect(try raised.start(limits: lower, prefs).ceilingUSD == 0.5)
    }

    @Test func equalMeansTheSameYes() throws {
        let when = Date(), a = try PlanApproval(plan: TestPlan(), amount: .planMaximum, limits: none, monthUsed: nil, approvedAt: when), copy = a
        #expect(a == copy)
        #expect(try a != PlanApproval(plan: TestPlan(), amount: .planMaximum, limits: none, monthUsed: nil, approvedAt: when))
    }
}
