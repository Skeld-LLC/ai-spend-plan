// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import AISpendPlan

@Suite struct Ledger {
    let prefs = Prefs()
    var ledger: MonthlySpendLedger { prefs.ledger }
    let calendar = Calendar(identifier: .gregorian)
    var december: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 13))! }
    var january: Date { calendar.date(byAdding: .month, value: 1, to: december)! }

    @Test func itKeepsOneFigureAMonth() {
        #expect(ledger.key(for: december) == "app.spent.2026-12")
        ledger.add(0.25, at: december); ledger.add(0.5, at: december)
        ledger.add(-1, at: december); ledger.add(.nan, at: december); ledger.add(.infinity, at: december); ledger.add(0, at: december)
        #expect(ledger.spent(thisMonthAt: december) == 0.75)
        #expect(prefs.store.double(forKey: "app.spent.2026-12") == 0.75)
        #expect(ledger.spent(thisMonthAt: january) == 0)
    }

    @Test func amountsAddedAtTheSameMomentAllCount() async {
        let when = december, prefs = prefs
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { for _ in 0..<250 { MonthlySpendLedger(keyPrefix: "app.spent", suiteName: prefs.name).add(0.01, at: when) } } }
        }
        #expect(near(ledger.spent(thisMonthAt: when).map { ($0 * 100).rounded() / 100 }, 20))
        #expect(near((prefs.store.double(forKey: "app.spent.2026-12") * 100).rounded() / 100, 20), "and all of it is in the preferences, not only in memory")
    }

    @Test func runsThatEachMakeTheirOwnLedgerShareTheMonth() async throws {
        for _ in 0..<50 {
            let prefs = Prefs(), limits = SpendingLimits(perMonthUSD: 1)
            let sent = await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<4 {
                    group.addTask {
                        let run = try? PlanApproval(plan: TestPlan(statedMaximumUSD: 1), amount: .planMaximum, limits: SpendingLimits(), monthUsed: nil)
                            .startRun(sending: "the text", to: "Provider", model: "a-model", limits: limits, ledger: MonthlySpendLedger(keyPrefix: "app.spent", suiteName: prefs.name))
                        return (try? await run?.request(worstUSD: 1) { (true, costUSD: 1) }) ?? false
                    }
                }
                return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
            }
            #expect(sent == 1 && prefs.month == 1)
        }
    }

    @Test func withNoSuiteItIsInTheAppsOwnPreferences() {
        let own = MonthlySpendLedger(keyPrefix: "ai-spend-plan-tests-\(UUID().uuidString)"), key = own.key(for: december)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        own.add(0.25, at: december)
        #expect(UserDefaults.standard.double(forKey: key) == 0.25)
    }

    @Test func aFigureThatCannotBeReadIsNotKnownAndIsNotWrittenOver() {
        let key = ledger.key(for: december)
        for bad in ["garbage", "-4", "inf"] {
            prefs.store.set(bad, forKey: key)
            #expect(ledger.spent(thisMonthAt: december) == nil)
            #expect(!ledger.add(1, at: december))
            #expect(prefs.store.string(forKey: key) == bad)
        }
        ledger.correct(to: .nan, at: december); ledger.correct(to: -1, at: december)
        #expect(ledger.spent(thisMonthAt: december) == nil)
        ledger.correct(to: 7.5, at: december)
        #expect(ledger.add(1, at: december))
        #expect(ledger.spent(thisMonthAt: december) == 8.5)
    }

    @Test func moneySetAsideThatCannotBeReadIsNotKnownEither() {
        let held = ledger.key(for: december) + ".held"
        for bad in ["garbage", ["x": "garbage"], ["x": 1, "y": -1]] as [Any] {
            prefs.store.set(bad, forKey: held)
            #expect(ledger.spent(thisMonthAt: december) == nil)
            #expect(!ledger.add(1, at: december))
        }
        ledger.correct(to: 2, at: december)
        #expect(ledger.spent(thisMonthAt: december) == 2)
    }

    @Test func aRequestThatWasOutWhenTheAppQuitCountsUntilTheMonthIsCorrected() {
        prefs.store.set(1.5, forKey: ledger.key(for: december))
        prefs.store.set(["an earlier launch/a request": 4], forKey: ledger.key(for: december) + ".held")
        #expect(ledger.spent(thisMonthAt: december) == 5.5)
        ledger.add(1, at: december)
        #expect(ledger.spent(thisMonthAt: december) == 6.5)
        ledger.correct(to: 3, at: december)
        #expect(ledger.spent(thisMonthAt: december) == 3)
        #expect(prefs.store.object(forKey: ledger.key(for: december) + ".held") == nil)
    }

    @Test func aCorrectionKeepsWhatIsOutNow() throws {
        let m = try meter(5, prefs), hold = try m.hold(4)
        ledger.correct(to: 7.5)
        #expect(ledger.spent() == 11.5)
        m.settle(hold, costUSD: 0.1)
        #expect(near(ledger.spent(), 7.6))
    }

    @Test func aRequestSentWhileTheMonthWasNotKnownCountsAfterTheCorrection() throws {
        prefs.store.set("garbage", forKey: ledger.key(for: Date()))
        let m = try meter(5, prefs), hold = try m.hold(4)
        #expect(ledger.spent() == nil)
        ledger.correct(to: 7.5)
        #expect(ledger.spent() == 11.5)
        m.settle(hold, costUSD: 4)
        #expect(ledger.spent() == 11.5)
    }
}

/// Code that hears of a change to the preferences may use everything here, whatever thread it runs on.
@Suite struct Listeners {
    let name = newSuiteName()

    /// Runs `work` on a thread of its own and says whether it came to an end.
    func ends(_ work: @escaping @Sendable () -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        Thread { work(); done.signal() }.start()
        return done.wait(timeout: .now() + 10) == .success
    }

    /// As a listener on the main queue does: the thread that wrote waits until the listener has run on another thread.
    func elsewhere(_ work: @escaping @Sendable () -> Void) { #expect(ends(work)) }

    @Test(arguments: [false, true]) func mayReadAndWriteTheLedgerAndTheRun(onAnotherThread: Bool) throws {
        let defaults = TellingDefaults(suiteName: name)!, ledger = MonthlySpendLedger(keyPrefix: "x", defaults: defaults), heard = Prefs()
        defer { defaults.told = nil; removeSuite(name, from: defaults) }
        let run = try PlanApproval(plan: TestPlan(statedMaximumUSD: 1), amount: .planMaximum, limits: SpendingLimits(), monthUsed: nil)
            .startRun(sending: "the text", to: "Provider", model: "a-model", limits: SpendingLimits(perMonthUSD: 5), ledger: ledger)
        let listener: @Sendable () -> Void = {
            #expect(run.heldUSD + run.spentUSD <= 1)
            // The first few times it writes too, which tells it again.
            if (ledger.spent() ?? 0) < 2 { ledger.add(0.5) }
            heard.ledger.add(1)
        }
        defaults.told = { onAnotherThread ? elsewhere(listener) : listener() }
        #expect(ends {
            guard let hold = try? run.hold(0.5) else { Issue.record("no room"); return }
            run.settle(hold, costUSD: 0.25)
            ledger.correct(to: 3)
        })
        #expect((heard.month ?? 0) >= 4)
        #expect(ledger.spent() == 3 && defaults.double(forKey: ledger.key(for: Date())) == 3)
    }
}
