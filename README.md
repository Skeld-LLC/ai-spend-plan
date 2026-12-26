# AISpendPlan

A Swift package with the rules for spending money on AI calls on a person's behalf: their own limits, a plan that says what it will cost before anything is sent, a yes that is a ceiling in dollars, and a meter that keeps the run under it.

The person says yes to an amount for one run. They can also give a standing approval, up to an amount they set. Then a run inside that amount goes ahead without asking them each time.

It suits an app where the person pays for the AI calls, for example with their own API key.

## What it does not do

- **It has no screens and no wording.** Problems and limits are values, and the app says them its own way. Showing the plan before the yes is the app's part too.
- **It sends nothing and fetches nothing.** The app makes each request inside a closure that the meter calls. A request that the app sends any other way is not counted.
- **It has no list of prices.** The app keeps its own table, with the day each price was taken.
- **It does not know the invoice.** It counts tokens at the prices in the app's table. What the provider charges is what is owed.
- **It works inside one program.** The monthly figure is in the app's own preferences. A second program or a second device has its own.

## Install

Add it to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Skeld-LLC/ai-spend-plan", exact: "0.2.1"),
],
targets: [
    .target(name: "MyApp", dependencies: [.product(name: "AISpendPlan", package: "ai-spend-plan")]),
]
```

In Xcode: File, Add Package Dependencies, then the same address.

Swift 6 or later, macOS 13 or iOS 16 or later, with no other packages. It also builds on Linux, where the tests run. There it takes [swift-crypto](https://github.com/apple/swift-crypto) in place of CryptoKit.

## Use

```swift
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
```

The model and its prices are examples. The app keeps the real ones, each with the day it was taken.

## What it promises

- **No limit unless the person sets one.** `SpendingLimits` is the person's preference, and the app chooses where it is kept. A saved limit that cannot be read counts as 0, so it blocks until it is set again; it never turns into "no limit".
- **Typed amounts are read as typed or refused.** "0.50", "$4.50" and "1,250.50" are amounts. "0,50", "2,5" and "0,500" are refused, because in much of the world they mean cents. So are "$" alone, "1e3" and "0x10".
- **A plan that does not add up cannot be approved.** That is a plan with no stated most, or one that expects to cost more than the most it states. A plan whose most is 0 is free.
- **What is not known is never counted as nothing.** With a monthly limit set, a month whose spending cannot be read has nothing left to approve. A request that came back without token counts, or failed, counts at the most it could have cost.
- **A yes is one amount, for one run.** The app says which amount (`.upTo`, or `.planMaximum` when the person said yes to all of it). `PlanApproval` cannot be changed after it is made. It starts one run, only for the text, the service and the model the person saw, and a second try is refused.
- **The amount is never above a limit.** `AmountRange` lowers the plan's most by the person's run limit and by what is left of their month. If the app offers to raise the run limit for one run, only the person picks that (`RunLimitRaise`). It changes no setting, the monthly limit still holds, and a raise that needs more than can be approved is refused.
- **A run stays under the yes.** `RunMeter.request` sets aside the most a request could cost before it goes out, for the run and for the month in one step, and always counts it afterwards. Requests sent together, and runs at the same time, cannot count on the same dollars. A request that was out when the app quit stays counted at the most it could have cost. If a request turns out to cost more than the most the app said it could, all of it is counted, and once the yes is used up nothing more is sent.
- **A standing approval is the person's own.** `StandingApproval` (up to this much a run, optionally up to this much a month) lets a plan go ahead without asking. Their limits hold too, its month amount holds through the run, one that was taken back starts nothing, and a saved one never comes back wider than it was given.
- **Prices are given, never fetched.** `ModelPrice` is an entry with a date in a table the app keeps, and can say how old it is. A price list fetched live can change or break under a running app. Something the model charges for with no price in the table makes the cost unknown, not free.

## What the app still has to do

- Work out the estimate and the most. Every promise above rests on the most being a true most for each request: all the text that goes out, the instructions and what the service puts around it too, and the longest answer the request allows. `ModelPrice.mostTokens(in:)` counts a byte as a token; a character can be many.
- Give `startRun` the text it is about to send, not the text it made the plan from.
- Use one `MonthlySpendLedger` name for every feature that shares a monthly limit. Two names are two months.
- Spend from one program. The ledger is one figure a month in the app's preferences, and nothing there can stop a second program: a helper that spends reports to the app, or keeps its own record in a file or database with a real lock.
- Say that the figures are estimates.

[docs/DESIGN.md](docs/DESIGN.md) says why it works this way, what was tried and dropped, and what the known limits are.

## Other tools

Looked at on December 26, 2026. These also keep AI calls inside a budget:

- [LiteLLM](https://github.com/BerriAI/litellm) (Python, a library and a server) has budgets for each user and key.
- [floe-guard](https://github.com/Floe-Labs/floe-guard) (Python and TypeScript) counts what an AI agent's calls cost and blocks the call that would cross a ceiling set in the code.
- [llm-gateway-shield-kit](https://github.com/rajatslakhina/llm-gateway-shield-kit) (Swift) is a gateway between an iOS app and a model vendor, with token budgets for each account and each install.

They protect the budget of whoever runs the server or the agent. If that is what you need, use one of them. This package covers the part inside an app that belongs to the person: the plan they see, the amount they say yes to, and their own limits.

## Tests

`swift test`, on a Mac or on Linux. They pass on Linux with Swift 6.1 and 6.2. With Swift 6.0 the package builds, but one test file does not, so `swift test` stops there. `.github/workflows/test.yml` runs them on Linux where GitHub Actions is turned on, and on a Mac when started by hand.

The example above is copied word for word from `Tests/AISpendPlanTests/ReadmeTests.swift`, and a test compares the two.

`Tests/AISpendPlanTests/Resources/spend_vectors.json` is a list of examples of the rules with the right answers, in plain JSON. The tests here run all of them. If you need the same rules in another language, run the same file there. Its parts are explained in [docs/DESIGN.md](docs/DESIGN.md).

What changed between versions is in [CHANGELOG.md](CHANGELOG.md).

## License

Copyright Skeld LLC.

This package is under the Mozilla Public License 2.0. The full text is in [LICENSE](LICENSE).

Nothing from other projects is copied into it. When it is built on Linux, Swift Package Manager downloads [swift-crypto](https://github.com/apple/swift-crypto) and [swift-asn1](https://github.com/apple/swift-asn1), which swift-crypto needs. Both are from Apple, under the Apache License 2.0. On a Mac or an iPhone nothing is downloaded.
