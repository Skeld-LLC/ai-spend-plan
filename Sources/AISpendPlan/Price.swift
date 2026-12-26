// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// A model's published prices with the day they were taken. The app supplies the table; nothing here fetches a price, because a live price list can change or break under a running app, and
/// every figure built from it is an estimate the plan must date.
public struct ModelPrice: Sendable, Equatable {
    /// So many dollars for so many of something: 0.25 for 1,000,000 tokens read from a cache, or 0.01 for 1 minute of audio (example figures).
    public struct Rate: Sendable, Equatable {
        public let usd: Double
        public let per: Double
        public init(usd: Double, per: Double) { self.usd = usd; self.per = per }
    }

    public var model: String
    public var inputPerMillionUSD: Double
    public var outputPerMillionUSD: Double
    /// What else this model charges for, under the app's own names ("cache read tokens", "audio minutes").
    public var otherRates: [String: Rate]
    /// The day the figures were taken: shown with every estimate, and what `ageInDays` counts from. `day(_:_:_:)` makes one.
    public var takenOn: Date
    /// Where they were taken from, in the app's words ("the provider's price page").
    public var source: String

    public init(model: String, inputPerMillionUSD: Double, outputPerMillionUSD: Double, otherRates: [String: Rate] = [:], takenOn: Date, source: String) {
        self.model = model; self.inputPerMillionUSD = inputPerMillionUSD; self.outputPerMillionUSD = outputPerMillionUSD; self.otherRates = otherRates; self.takenOn = takenOn; self.source = source
    }

    /// Midday in Greenwich on that day, so it is shown as the same day almost everywhere.
    public static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    /// Whole days since the prices were taken, so an app can say "these prices are seven weeks old". Never below 0.
    public func ageInDays(at now: Date = Date()) -> Int { max(0, Int((now.timeIntervalSince(takenOn) / 86_400).rounded(.down))) }

    /// A safe count of the tokens a text can come to, for the most a request could cost: one for each byte. A tokenizer that works from the text's bytes never makes more, and one token a
    /// character is not enough (one family emoji is 1 character and 11 tokens for some models). Count everything that is sent, instructions too, and add some for what the service puts around it.
    public static func mostTokens(in texts: String...) -> Int { texts.reduce(0) { $0 + $1.utf8.count } }

    /// What a request cost, or could cost, by its counts. `other` holds whatever else it uses, by the names in `otherRates`.
    ///
    /// nil when it is not known: a count is missing (nil, as it is when the provider sent none) or below 0, or something has no usable rate. Not known is not free. Pass the nil on: a plan, an
    /// approval and a `RunMeter` each know what to do with it.
    public func costUSD(inputTokens: Int?, outputTokens: Int?, other: [String: Double?] = [:]) -> Double? {
        guard let inputTokens, let outputTokens, inputTokens >= 0, outputTokens >= 0 else { return nil }
        var total = Double(inputTokens) / 1_000_000 * inputPerMillionUSD + Double(outputTokens) / 1_000_000 * outputPerMillionUSD
        for (name, amount) in other {
            guard let amount, amount >= 0, let rate = otherRates[name], rate.per > 0, rate.usd >= 0 else { return nil }
            total += amount / rate.per * rate.usd
        }
        return inputPerMillionUSD >= 0 && outputPerMillionUSD >= 0 ? knownSpend(total) : nil
    }
}
