// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
import AISpendPlan

@Suite struct Prices {
    /// Example prices for a model that does not exist.
    let price = ModelPrice(model: "a-model", inputPerMillionUSD: 4, outputPerMillionUSD: 20,
                           otherRates: ["cache read tokens": .init(usd: 0.4, per: 1_000_000), "audio minutes": .init(usd: 0.006, per: 1), "broken": .init(usd: 1, per: 0)],
                           takenOn: ModelPrice.day(2026, 11, 3), source: "the provider's price page")

    @Test func theyAreWorkedOutFromTheTable() {
        #expect(price.costUSD(inputTokens: 1_000_000, outputTokens: 500_000) == 14)
        #expect(price.costUSD(inputTokens: 0, outputTokens: 0) == 0)
    }

    @Test func aCountThatIsMissingOrImpossibleIsNotFree() {
        #expect(price.costUSD(inputTokens: nil, outputTokens: 500_000) == nil)
        #expect(price.costUSD(inputTokens: 1_000_000, outputTokens: nil) == nil)
        #expect(price.costUSD(inputTokens: -1, outputTokens: 500_000) == nil)
        #expect(price.costUSD(inputTokens: 1_000_000, outputTokens: -1) == nil)
        #expect(price.costUSD(inputTokens: 0, outputTokens: 0, other: ["audio minutes": nil]) == nil)
        #expect(price.costUSD(inputTokens: 0, outputTokens: 0, other: ["audio minutes": -5]) == nil)
        #expect(ModelPrice(model: "m", inputPerMillionUSD: -4, outputPerMillionUSD: 20, takenOn: Date(), source: "").costUSD(inputTokens: 1, outputTokens: 1) == nil)
        #expect(ModelPrice(model: "m", inputPerMillionUSD: .nan, outputPerMillionUSD: 20, takenOn: Date(), source: "").costUSD(inputTokens: 1, outputTokens: 1) == nil)
    }

    @Test func otherThingsAreChargedByNameAndOneWithNoRateIsNotFree() {
        #expect(near(price.costUSD(inputTokens: 0, outputTokens: 500_000, other: ["cache read tokens": 2_000_000, "audio minutes": 10]), 10.86))
        #expect(price.costUSD(inputTokens: 0, outputTokens: 0, other: [:]) == 0)
        #expect(price.costUSD(inputTokens: 0, outputTokens: 0, other: ["images": 1]) == nil)
        #expect(price.costUSD(inputTokens: 0, outputTokens: 0, other: ["broken": 1]) == nil)
        #expect(price.costUSD(inputTokens: 0, outputTokens: 0, other: ["audio minutes": .nan]) == nil)
    }

    @Test func theMostTokensOfATextIsItsBytes() {
        #expect(ModelPrice.mostTokens(in: "Good morning") == 12)
        #expect(ModelPrice.mostTokens(in: "Goedemorgen", "é", "") == 13)
        // Counted with a tokenizer that models use (OpenAI's o200k): fifty of these flags are 1,300 tokens, and fifty characters.
        let flags = String(repeating: "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}", count: 50)
        #expect(flags.count == 50 && ModelPrice.mostTokens(in: flags) == 1400)
    }

    @Test func theirAgeCanBeSaid() {
        #expect(price.ageInDays(at: ModelPrice.day(2026, 12, 22)) == 49)
        #expect(price.ageInDays(at: ModelPrice.day(2026, 11, 3)) == 0)
        #expect(price.ageInDays(at: ModelPrice.day(2026, 1, 1)) == 0)
        #expect(ModelPrice.day(1970, 1, 2) == Date(timeIntervalSince1970: 86_400 * 1.5))
    }
}
