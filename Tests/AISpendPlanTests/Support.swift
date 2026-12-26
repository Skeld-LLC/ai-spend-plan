// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import AISpendPlan

/// The name of a preference suite no other test uses. On Apple systems it is a path in the temporary folder, so the suite's file goes there: clearing a suite empties its file and leaves it, and in
/// ~/Library/Preferences those would pile up.
func newSuiteName() -> String {
    let name = "ai-spend-plan-tests-\(UUID().uuidString)"
    #if canImport(Darwin)
    return NSTemporaryDirectory() + name
    #else
    return name
    #endif
}

/// Empties the suite and deletes its file. The system may still write an empty one after this, in the temporary folder, which it clears by itself.
func removeSuite(_ suite: String, from store: UserDefaults) {
    store.removePersistentDomain(forName: suite)
    #if canImport(Darwin)
    store.synchronize()
    try? FileManager.default.removeItem(atPath: suite + ".plist")
    #endif
}

/// Preferences of their own for one test, removed afterwards: keep it in the suite, which lives as long as the test. `UserDefaults` may be used from any thread; this says so where a test runs
/// several tasks.
final class Prefs: @unchecked Sendable {
    let store: UserDefaults
    let ledger: MonthlySpendLedger
    let name = newSuiteName()
    init() {
        store = UserDefaults(suiteName: name)!
        ledger = MonthlySpendLedger(keyPrefix: "app.spent", suiteName: name)
    }
    deinit { removeSuite(name, from: store) }
    var month: Double? { ledger.spent() }
}

/// Preferences that behave as they do on a Mac or an iPhone, where Linux does not: whoever listens for changes hears of one on the thread that wrote, before `set` returns.
final class TellingDefaults: UserDefaults {
    nonisolated(unsafe) var told: (() -> Void)?
    override func set(_ value: Double, forKey key: String) { super.set(value, forKey: key); told?() }
    override func set(_ value: Any?, forKey key: String) { super.set(value, forKey: key); told?() }
    override func removeObject(forKey key: String) { super.removeObject(forKey: key); told?() }
}

struct TestPlan: SpendPlan, Equatable {
    var destination = "Provider"; var model = "a-model"; var whatIsSent = ["the text"]
    var statedEstimateUSD: Double? = 0.1; var statedMaximumUSD: Double? = 0.5
    var pricesTakenOn: Date? = ModelPrice.day(2026, 12, 1); var digest = PlanDigest.of("the text")
}

func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }

/// The error `body` throws, or nil when it does not.
func problem<E: Error>(_ body: () throws(E) -> Void) -> E? { do { try body(); return nil } catch { return error } }

extension Result { var isSuccess: Bool { if case .success = self { return true }; return false } }

extension PlanApproval where Plan == TestPlan {
    /// Starts a run for exactly what `TestPlan` says.
    func start(limits: SpendingLimits = SpendingLimits(), standing: StandingApproval? = nil, _ prefs: Prefs) throws(RunRefusal) -> RunMeter {
        try startRun(sending: "the text", to: "Provider", model: "a-model", limits: limits, standing: standing, ledger: prefs.ledger)
    }
}

/// A run that may spend `most`, with no estimate.
func meter(_ most: Double, _ limits: SpendingLimits, _ prefs: Prefs) throws -> RunMeter {
    try PlanApproval(plan: TestPlan(statedEstimateUSD: nil, statedMaximumUSD: most), amount: .planMaximum, limits: SpendingLimits(), monthUsed: nil).start(limits: limits, prefs)
}
func meter(_ most: Double, _ prefs: Prefs) throws -> RunMeter { try meter(most, SpendingLimits(), prefs) }
