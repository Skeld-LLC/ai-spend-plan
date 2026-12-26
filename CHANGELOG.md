# Changes

0.2.1 is the first public version. The versions before it were used only inside our own apps and can't be downloaded. Their entries stay because the reasons behind the code are in them.

## 0.2.1 (December 26, 2026)

- The first public version, under the Mozilla Public License 2.0.
- The code is the same as in 0.2.0, apart from the license notice at the top of each file and the wording of a few comments.
- README: how to install the package, what it does not do, that a standing approval lets a run go ahead without asking, and the license. The example now imports Foundation, which it needs to build on its own, and says that its prices are examples.
- README: two promises say more exactly what the code does. A request that was out when the app quit counts at its most, and the ones that had come back count at their real cost. A run ends after a request that cost more than its stated most only when the yes is used up.
- README: the comparison with other tools names only the ones that were opened, with the date.
- `docs/DESIGN.md` says why the package works the way it does, and explains the parts of the shared examples file.
- Tests: no check was changed or removed. The example in `ReadmeTests.swift` has the same new import and comment as the README, and the sentence that describes the shared examples file is new.
- The test workflow covers pushes to `main` and pull requests.

## 0.2.0 (December 22, 2026)

Fixes what two reviews of 0.1.0 found. An app that moves from 0.1.0 has to change code: see the table.

### Breaking

| 0.1.0 | 0.2.0 |
|---|---|
| `SpendApproval.range(maximum:estimate:monthUsed:limits:raising:raiseNeeded:)` | `AmountRange.forPlan(maximum:estimate:monthUsed:limits:raise:)` |
| `raising: false` | `raise: .notOffered`, or `.declined` when the plan offers it and the person kept their limit |
| `raising: true, raiseNeeded: x` | `raise: .picked(atLeast: x)` |
| (nothing) | `raise: .undecided` while the person has not picked; the answer is `.choiceNeeded`, which 0.1.0 had and never gave |
| `SpendApproval.amount(from: text, in: range)` | `range.amount(from: text)` |
| `SpendApproval.validate(value, in: range)` | `range.validate(value)` |
| `SpendApproval.roundedUpToCent(x)` | `AmountRange.roundedUpToCent(x)` |
| `ApprovalRange`, `ApprovalProblem` | `AmountRange` (made only by `forPlan`), `AmountProblem` |
| `SpendApproval.extra(needed:limits:monthUsed:)`, `ExtraApproval` | `ExtraAmount.read(needed:limits:monthUsed:)`, `ExtraAmount` |
| `PlanApproval(plan:approvedAt:)` | `PlanApproval(plan:amount:limits:monthUsed:raise:approvedAt:)`, which can throw. `amount` is `.upTo(dollars)` or `.planMaximum`. It carries `ceilingUSD`, and nothing in it can be changed |
| `approval.covers(digest:)` | `approval.startRun(sending:to:model:limits:standing:ledger:)`, which checks the text itself, uses the yes up and gives the run its meter |
| two `PlanApproval`s with the same plan and time are equal | only copies of the same yes are equal |
| `SpendPlan.estimatedUSD`, `maximumUSD`, `pricesDated: String` | `statedEstimateUSD: Double?`, `statedMaximumUSD: Double?`, `pricesTakenOn: Date?` |
| `ModelPrice(..., dated: String)` | `ModelPrice(..., otherRates:, takenOn: Date, source: String)`; `ModelPrice.day(2026, 11, 3)` makes the date |
| `SpendingLimits.Keys(run:month:)` for limits | `SpendingLimits.Keys(runLimit:monthLimit:)`; what is saved stays where it is |
| `SpendingLimits.Keys(run:month:)` for a standing approval | `StandingApproval.Keys(runAmount:monthAmount:)`; the same |
| `StandingApproval.Problem` | new cases `monthNotKnown`, `estimateDoesNotFit`, `limits` |
| `LimitReached` | new case `monthNotKnown` |
| `MonthlySpendLedger(keyPrefix:)`, with `defaults:` in every call | `MonthlySpendLedger(keyPrefix:suiteName:)`, where no suite means the app's own preferences, and no `defaults:` in the calls. It is no longer `Equatable` |
| `ledger.spent(...)` gives `Double` | gives `Double?`: nil when the saved figure cannot be read |
| `price.costUSD(inputTokens: Int, outputTokens: Int)` gives `Double` | takes `Int?` and gives `Double?`: nil when a count is missing or below 0 |
| `limits.reached(byMaximum:monthSpentUSD: Double)` | takes `Double?` |

What is saved on disk keeps its keys and its shape. The ledger has one new key, `<prefix>.<yyyy>-<mm>.held`, which is there only while a request is out.

### Answers that changed

- "0,500" was read as 500 dollars, "1e3" as 1,000, "0x10" as 16 and "1$2" as 12, and "$" alone meant no limit. All are refused now. ".50" and "5." still work.
- A plan with an estimate and no stated most could be approved up to its estimate. It is refused.
- A plan that expects to cost more than its own most is refused, and so is one whose estimate is not an amount.
- With a monthly limit set, a month whose spending is not known counted as 0. It is refused.
- Raising the run limit for one run accepted less than the raise needs when the month had too little left. It says so instead.
- A standing approval with a month amount of 0, or one that could not be read, came back from the preferences with no month amount at all. It comes back as 0 and allows nothing.
- A saved limit that cannot be read counts as 0 and blocks. It used to be read as 0 for text and as itself when negative or not a number.
- A fraction of a cent left of a limit was offered as 0.01. When it does not hold the plan's estimate, nothing is offered.

Three expectations in the 0.1.0 tests asserted the old answers and were changed for them: "a plan with only an estimate can be approved up to it", "a standing approval saved with a month of 0 loads with no month", and "two approvals with the same plan and time are equal". A fourth, which used an estimate above the plan's most to test where the control starts, now uses a plan that adds up. Every other 0.1.0 expectation is still tested, under the new names.

### New

- `PlanApproval.startRun` and `RunMeter.request`: money is set aside before each request and counted after it, for the run and for the month. A request waits when only the run's own requests are in the way.
- `PlanApproval(plan:standing:limits:monthUsed:)`: a yes made from the person's standing approval, inside their limits too. Its run needs the standing approval as it is then, and keeps to its month amount.
- `MonthlySpendLedger.correct(to:)`. Adding to the ledger is one step for the whole app, so amounts added at the same moment all count (0.1.0 lost some), nothing is locked while the preferences are written, and a figure that cannot be read is left alone instead of being written over.
- `PlanDigest.of(data)`, for plans that send something other than text.
- `ModelPrice.mostTokens(in:)`, a safe count for the most a request could cost.
- `ModelPrice.otherRates` for what is not input or output tokens, and `ageInDays`.
- Tests on Linux, on GitHub for every push, and a shared list of examples in JSON.

## 0.1.0 (December 13, 2026)

First version: spending limits, a monthly ledger, dated prices, plans and approvals, the range of amounts a person may approve, and standing approvals.
