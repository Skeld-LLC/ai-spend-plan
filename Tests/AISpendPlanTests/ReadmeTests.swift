// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The example in README.md, word for word, so that it always builds and does what the README says.
import Testing

// README begin
import AISpendPlan
import Foundation

struct Translation: SpendPlan {
    let text: String, price: ModelPrice
    let destination = "Example Provider", whatIsSent = ["the page you chose"]
    var model: String { price.model }
    // The app's own guess, and the most it can come to: every byte a token, some more for what the service puts around the text, and the longest answer the request allows.
    var statedEstimateUSD: Double? { price.costUSD(inputTokens: text.count / 4, outputTokens: text.count / 4) }
    var statedMaximumUSD: Double? { price.costUSD(inputTokens: ModelPrice.mostTokens(in: text) + 100, outputTokens: 4_000) }
    var pricesTakenOn: Date? { price.takenOn }
    var digest: String { PlanDigest.of(text) }
}

func translate(_ text: String, amountTyped: String, suite: String?, send: (String) async throws -> (words: String, tokensIn: Int?, tokensOut: Int?)) async throws -> String {
    let limits = SpendingLimits.load(from: UserDefaults(suiteName: suite) ?? .standard, keys: .init(runLimit: "limit.run", monthLimit: "limit.month"))
    let ledger = MonthlySpendLedger(keyPrefix: "spent", suiteName: suite)
    // Example prices for a model that does not exist. Put in what your provider's price page says, and the day you read it.
    let price = ModelPrice(model: "a-model", inputPerMillionUSD: 4, outputPerMillionUSD: 20, takenOn: ModelPrice.day(2026, 11, 3), source: "the provider's price page")

    // 1. The plan, on screen before anything is sent, with a box for the amount: it starts at range.defaultAmount and goes up to range.ceiling.
    let plan = Translation(text: text, price: price), monthUsed = ledger.spent()
    let range = try AmountRange.forPlan(maximum: plan.statedMaximumUSD, estimate: plan.statedEstimateUSD, monthUsed: monthUsed, limits: limits).get()

    // 2. The person's yes, made where they press Send and nowhere else.
    let approval = try PlanApproval(plan: plan, amount: .upTo(range.amount(from: amountTyped).get()), limits: limits, monthUsed: monthUsed)

    // 3. The run. It starts once, and only for the text, the service and the model they saw.
    let run = try approval.startRun(sending: text, to: "Example Provider", model: price.model, limits: limits, ledger: ledger)

    // 4. Every request goes through it, with the most that one request could cost. If there is no room for that, it is not sent.
    return try await run.request(worstUSD: plan.statedMaximumUSD) {
        let answer = try await send(text)
        return (answer.words, costUSD: price.costUSD(inputTokens: answer.tokensIn, outputTokens: answer.tokensOut))
    }
}
// README end

@Suite struct Readme {
    let prefs = Prefs()

    @Test func theExampleSpendsWhatItSays() async throws {
        let words = try await translate("Good morning", amountTyped: "0.09", suite: prefs.name) { _ in ("Goedemorgen", 12, 5) }
        #expect(words == "Goedemorgen")
        #expect(near(MonthlySpendLedger(keyPrefix: "spent", suiteName: prefs.name).spent(), 12 * 4e-6 + 5 * 20e-6))
    }

    @Test func theExampleCountsAFailedRequestAtItsMost() async {
        struct Down: Error {}
        await #expect(throws: Down.self) { try await translate("Good morning", amountTyped: "0.09", suite: prefs.name) { _ in throw Down() } }
        #expect(near(MonthlySpendLedger(keyPrefix: "spent", suiteName: prefs.name).spent(), (12 + 100) * 4e-6 + 0.08))
    }

    @Test func theExampleCountsAnAnswerWithNoTokenCountAtItsMost() async throws {
        _ = try await translate("Good morning", amountTyped: "0.09", suite: prefs.name) { _ in ("Goedemorgen", nil, nil) }
        #expect(near(MonthlySpendLedger(keyPrefix: "spent", suiteName: prefs.name).spent(), (12 + 100) * 4e-6 + 0.08))
    }

    @Test func theExampleSendsNothingWhenTheAmountIsTooSmall() async {
        await #expect(throws: SpendStop.self) { try await translate("Good morning", amountTyped: "0.01", suite: prefs.name) { _ in Issue.record("sent"); return ("", 0, 0) } }
        #expect(MonthlySpendLedger(keyPrefix: "spent", suiteName: prefs.name).spent() == 0)
    }

    @Test func theReadmeShowsThisExample() throws {
        let here = URL(fileURLWithPath: #filePath), root = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: here, encoding: .utf8), readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        let example = try #require(source.components(separatedBy: "\n// README begin\n").last?.components(separatedBy: "\n// README end\n").first)
        #expect(readme.contains("```swift\n" + example + "\n```"))
    }
}
