// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import AISpendPlan

/// The examples in Resources/spend_vectors.json. The file is plain JSON, so that a program in another language can run them too; docs/DESIGN.md explains its parts.
@Suite struct SharedExamples {
    struct File: Decodable {
        struct Cents: Decodable { let usd, expect: Double }
        struct Standing: Decodable { let name: String; let per_run: Double; let per_month: Double?; let month_used, estimate: Double; let covered: Bool; let room: Double? }
        struct Request: Decodable { let worst: Double; let sent: Bool; let cost: Double? }
        struct Run: Decodable { let name: String; let approved: Double; let run_limit, month_limit: Double?; let month_before: Double; let requests: [Request]; let spent, month_after: Double }
        struct Step: Decodable { let hold, settle, release: String?; let worst, cost: Double?; let sent: Bool? }
        struct Month: Decodable { let name: String; let month_limit: Double?; let month_before: Double; let steps: [Step]; let month_after: Double }
        struct Asked: Decodable { let run: Int; let worst: Double; let sent: Bool }
        struct Together: Decodable { let name: String; let per_run, per_month, month_before, estimate: Double; let runs: Int; let requests: [Asked]; let month_after: Double }
        let cents_up: [Cents]; let standing: [Standing]; let runs: [Run]; let months: [Month]; let standing_together: [Together]
    }
    let file: File

    init() throws {
        let url = try #require(Bundle.module.url(forResource: "spend_vectors", withExtension: "json", subdirectory: "Resources"))
        file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        try #require(!file.cents_up.isEmpty && !file.standing.isEmpty && !file.runs.isEmpty && !file.months.isEmpty && !file.standing_together.isEmpty)
    }

    @Test func wholeCents() { for c in file.cents_up { #expect(AmountRange.roundedUpToCent(c.usd) == c.expect, "\(c.usd)") } }

    @Test func standingApprovals() throws {
        for c in file.standing {
            let most = 1000.0, answer = StandingApproval(perRunUSD: c.per_run, perMonthUSD: c.per_month).ceiling(estimate: c.estimate, maximum: most, monthUsed: c.month_used)
            #expect(answer.isSuccess == c.covered, "\(c.name)")
            if c.covered { #expect(near(try answer.get(), try #require(c.room)), "\(c.name)") }
        }
    }

    @Test func oneRequestAtATime() throws {
        for run in file.runs {
            let prefs = Prefs()
            prefs.ledger.correct(to: run.month_before)
            // The yes comes before the limits are set, so that they are what stops the run.
            let meter = try meter(run.approved, SpendingLimits(perRunUSD: run.run_limit, perMonthUSD: run.month_limit), prefs)
            for (n, request) in run.requests.enumerated() {
                let hold = try? meter.hold(request.worst)
                #expect((hold != nil) == request.sent, "\(run.name), request \(n + 1)")
                if let hold { meter.settle(hold, costUSD: request.cost) }
            }
            #expect(near(meter.spentUSD, run.spent) && near(prefs.month, run.month_after), "\(run.name)")
        }
    }

    @Test func severalRunsInOneMonth() throws {
        for month in file.months {
            let prefs = Prefs()
            prefs.ledger.correct(to: month.month_before)
            var open: [String: (RunMeter, SpendHold)] = [:]
            for step in month.steps {
                if let name = step.hold {
                    let worst = try #require(step.worst)
                    let meter = try meter(worst, SpendingLimits(perMonthUSD: month.month_limit), prefs)
                    let hold = try? meter.hold(worst)
                    #expect((hold != nil) == step.sent, "\(month.name), \(name)")
                    if let hold { open[name] = (meter, hold) }
                } else if let name = step.settle {
                    let (meter, hold) = try #require(open[name]); meter.settle(hold, costUSD: step.cost)
                } else if let name = step.release {
                    let (meter, hold) = try #require(open[name]); meter.settle(hold, costUSD: 0)
                }
            }
            #expect(near(prefs.month, month.month_after), "\(month.name)")
        }
    }

    @Test func runsThatStartTogetherUnderAStandingApproval() throws {
        for c in file.standing_together {
            let prefs = Prefs(), standing = StandingApproval(perRunUSD: c.per_run, perMonthUSD: c.per_month)
            prefs.ledger.correct(to: c.month_before)
            let runs = try (0..<c.runs).map { _ in
                try PlanApproval(plan: TestPlan(statedEstimateUSD: c.estimate, statedMaximumUSD: 1000), standing: standing, limits: SpendingLimits(), monthUsed: c.month_before).start(standing: standing, prefs)
            }
            for (n, request) in c.requests.enumerated() { #expect(((try? runs[request.run].hold(request.worst)) != nil) == request.sent, "\(c.name), request \(n + 1)") }
            #expect(near(prefs.month, c.month_after), "\(c.name)")
        }
    }
}
