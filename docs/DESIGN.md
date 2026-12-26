# Why it works this way

What was chosen, why, what was tried and dropped, and what the known limits are.

## The most is stated, never guessed

A plan with only an estimate cannot be approved. Version 0.1.0 used the estimate as the most, which made an estimate of 0 look free. An app that wants that behavior states the estimate as the most itself, where a reader of the code can see it.

## Not known is not zero

This holds for the month's spending, a saved limit, a saved standing approval, a price that is missing from the table and a request with no token count. Each one either blocks or counts at its most. When that is wrong, the person is asked a question they did not need. When the other way is wrong, it is their money.

## A comma after a zero is refused

"0,500" is fifty cents to much of the world, and 0.1.0 read it as 500 dollars. A comma counts as a thousands separator only where one can stand: between groups of three, after a first group that does not start with 0.

Amounts are not read by the device's language settings, because the same text would then mean different money on two devices. "1,500" stays 1500. It is a normal way to write it, and the app should show a typed amount again before it is used.

## A yes is used once, and only by a run

`PlanApproval` is a value, so it can be copied, and the copies share one flag. The flag is taken when the run starts, not when the yes is checked, so a run that is refused because the text changed does not use it up. Work that goes on after a stop is a new plan and a new yes.

## The amount of a yes is always named

Leaving the amount out could mean "all of it". An app that forgets to pass what the person typed would then approve the plan's most. So `.upTo` and `.planMaximum` have no default.

## Money is set aside in the ledger itself

What a request could cost is written to the month before it goes out, and replaced with the real cost afterwards. The other way keeps the amounts set aside in memory and writes only real costs. Then two runs can take the same last dollars, and a request that was out when the app quit is forgotten. The price of this choice is that such a request stays counted at its most until the person corrects the month.

It is kept apart from what was spent, under `<month>.held`, each amount under the name of the launch that made it. So a correction replaces what was spent, keeps the requests that are out now, and drops the ones an earlier launch left behind.

## Preferences, not a database, and nothing locked while they are written

One figure a month in the app's preferences is enough for one app. It does not reach a second program. An app with helpers that spend needs a store with a real lock, and this package does not pretend to be one.

On a Mac or an iPhone, writing a preference runs whoever listens for changes before the write returns, and a listener on the main queue makes the writing thread wait for it. A lock held during the write would freeze an app whose "used this month" label reads the ledger. So a change is made in memory under a short lock, and written with nothing locked. Reading looks at the change first.

The change is known by its `UserDefaults` object, so the ledger takes the name of a suite and keeps one object for each. Two objects for one suite would each miss what the other has not saved yet.

## One call around a request, instead of a pair

Setting money aside and counting it afterwards could be two calls. A forgotten second call then makes the next request wait forever, and one task that sets aside two waits for itself. `RunMeter.request` takes the sending as a closure, so it always counts. The pair stays inside the package. A request made inside another one of the same run never waits for it.

The app does the sending, so the app says how a failure counts. It throws `NotCharged` when the request certainly cost nothing. Any other error counts at the most.

## The most tokens in a text is its bytes

Everything rests on the most being a true most. One token a character sounds safe and is not. Fifty emoji of a family of four are 50 characters in Swift and 550 tokens with OpenAI's o200k tokenizer. Fifty Scottish flags are 1,300 tokens (and 1,400 bytes).

Counting bytes makes the most for ordinary English about four times too high. That does not raise what the person pays: they see the estimate first, and only what was really used is counted. It does mean that a run can need a higher yes than it will spend.

## Limits and standing approvals have their own kinds of key

Both are two amounts, one for a run and one for a month, and they mean opposite things: "never more than this" and "go ahead up to this". With one key type, or the same labels, one could be read as the other by a slip that compiles.

## "Approval" means a yes

Only `PlanApproval` and `StandingApproval` carry the word. The sums around them are amounts: `AmountRange`, `AmountProblem`, `ExtraAmount`.

## Known limits

- The rules hold only for requests that go through `RunMeter.request`, and only as well as the app's own figure for the most a request could cost.
- When two threads change the ledger at the same moment, one of them saves for both, and a request may go out a moment before its amount is saved. The amount is lost only if the app ends in that moment. Waiting for the other thread would bring the freeze back.
- The person's limits and their standing approval are read when a run starts. Lowering a limit or taking the approval back changes the next run, not one that is under way.
- Dollars are added up as `Double`. Two amounts closer than a billionth of a dollar count as the same.
- Typed amounts are US dollars, with a point before the cents. No other currency and no other way of writing is read.

## The examples file

`Tests/AISpendPlanTests/Resources/spend_vectors.json` holds examples of the rules with the right answers, for this package's tests and for a program in another language that wants to keep the same rules. `SharedExamplesTests.swift` runs them and shows how each part is read. Amounts are US dollars, and `null` means that none is set.

| Part | What one example says |
|---|---|
| `cents_up` | `usd` rounded up to the next whole cent is `expect`. |
| `standing` | A standing approval of `per_run` and `per_month`, a month in which `month_used` is spent, and a plan that expects to cost `estimate`. `covered` says if it goes ahead without asking, and `room` is the most the run may then spend. The plan's own most is far above every amount here (the tests use 1,000). |
| `runs` | One run with a yes to `approved`, under the person's `run_limit` and `month_limit`, in a month that starts at `month_before`. The requests go one after the other. Each could cost `worst`; `sent` says if it may go out, and `cost` is what it really cost. At the end the run has `spent` and the month is at `month_after`. |
| `months` | Several runs in one month. `hold` sets `worst` aside for a run of that name, and `sent` says if there was room. `settle` puts the real `cost` in its place. `release` gives it back, because the request was never sent. The month ends at `month_after`, with what is still set aside counted in. |
| `standing_together` | `runs` runs that start at the same moment under one standing approval, each for a plan that expects `estimate`. The requests go in this order, `run` says from which run, and none has come back yet. |
