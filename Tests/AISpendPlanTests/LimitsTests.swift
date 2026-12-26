// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
import AISpendPlan

@Suite struct Limits {
    let keys = SpendingLimits.Keys(runLimit: "app.run", monthLimit: "app.month")
    let prefs = Prefs()

    @Test func nothingSetIsNoLimitAndSavedLimitsComeBack() {
        let d = prefs.store
        #expect(SpendingLimits.load(from: d, keys: keys) == SpendingLimits())
        SpendingLimits(perRunUSD: 2.5, perMonthUSD: 0).save(to: d, keys: keys)
        #expect(SpendingLimits.load(from: d, keys: keys) == SpendingLimits(perRunUSD: 2.5, perMonthUSD: 0))
        SpendingLimits(perRunUSD: nil, perMonthUSD: 10).save(to: d, keys: keys)
        #expect(d.object(forKey: "app.run") == nil)
        #expect(SpendingLimits.load(from: d, keys: keys) == SpendingLimits(perMonthUSD: 10))
    }

    @Test func aSavedLimitThatCannotBeReadBlocksInsteadOfVanishing() {
        let d = prefs.store
        for bad in ["garbage", "", "nan", "-5", "0x10"] {
            d.set(bad, forKey: "app.run")
            #expect(SpendingLimits.load(from: d, keys: keys) == SpendingLimits(perRunUSD: 0), "\(bad)")
        }
        d.set("2.5", forKey: "app.run")
        #expect(SpendingLimits.load(from: d, keys: keys) == SpendingLimits(perRunUSD: 2.5))
        d.set(["2.5"], forKey: "app.run")
        #expect(SpendingLimits.load(from: d, keys: keys) == SpendingLimits(perRunUSD: 0))
    }

    @Test(arguments: [("", nil), ("  \n", nil), ("  $4.50 ", 4.5), ("1,250.50", 1250.5), ("$1,250", 1250), ("12,345,678", 12_345_678), ("0", 0), ("0.50", 0.5), (".50", 0.5), ("$.5", 0.5), ("5.", 5), ("007", 7), ("1000", 1000)] as [(String, Double?)])
    func typedAmounts(text: String, value: Double?) {
        let parsed = SpendingLimits.parse(text)
        #expect(parsed.value == value && parsed.isValid)
    }

    @Test(arguments: ["0,50", "2,5", "0,500", "0,050", "00,500", "1,2345", ",5", "12,34,567", "1,250,50", "1.250,50", "1.2.3", "-1", "+5", "abc", "inf", "nan", "1e3", "0x10", "1p3", "$", "$ 5", "5$", "$$5", "1$2", "$-1", ".", "1 000",
                      "٣", "€5", String(repeating: "9", count: 400)])
    func notAmounts(text: String) {
        let parsed = SpendingLimits.parse(text)
        #expect(parsed.value == nil && !parsed.isValid)
    }

    @Test func aPlanSaysWhichLimitsItsMostReaches() {
        let limits = SpendingLimits(perRunUSD: 1, perMonthUSD: 10)
        #expect(limits.reached(byMaximum: 0.5, monthSpentUSD: 2) == [])
        #expect(limits.reached(byMaximum: 1.5, monthSpentUSD: 2) == [.run(limit: 1)])
        #expect(limits.reached(byMaximum: 1.5, monthSpentUSD: 9.5) == [.run(limit: 1), .month(limit: 10, left: 0.5)])
        #expect(SpendingLimits(perMonthUSD: 10).reached(byMaximum: 1, monthSpentUSD: 12) == [.month(limit: 10, left: 0)])
        #expect(SpendingLimits().reached(byMaximum: 1e9, monthSpentUSD: 1e9) == [])
    }

    @Test func exactlyTheLimitDoesNotReachIt() {
        #expect(SpendingLimits(perRunUSD: 0.3).reached(byMaximum: 0.1 + 0.2, monthSpentUSD: nil) == [])
        #expect(SpendingLimits(perMonthUSD: 0.3).reached(byMaximum: 0.2, monthSpentUSD: 0.1) == [])
    }

    @Test func whatIsNotKnownIsSaidAndNeverCountsAsNothing() {
        let limits = SpendingLimits(perRunUSD: 1, perMonthUSD: 10)
        #expect(limits.reached(byMaximum: 0.5, monthSpentUSD: nil) == [.monthNotKnown(limit: 10)])
        #expect(limits.reached(byMaximum: 0.5, monthSpentUSD: .nan) == [.monthNotKnown(limit: 10)])
        #expect(limits.reached(byMaximum: .nan, monthSpentUSD: 0) == [.run(limit: 1), .month(limit: 10, left: 10)])
        #expect(SpendingLimits(perRunUSD: -3).reached(byMaximum: 0.5, monthSpentUSD: nil) == [.run(limit: 0)])
        #expect(SpendingLimits(perRunUSD: .nan).reached(byMaximum: 0.5, monthSpentUSD: nil) == [.run(limit: 0)])
    }
}
