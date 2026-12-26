// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// What a plan for paid AI work says before anything is sent. An app's own plan type conforms (it may carry more), so the approval below works for any of them. What the app cannot work out is
/// nil, never a guess: a plan with no stated most cannot be approved.
public protocol SpendPlan: Sendable {
    /// Who the text goes to, and on which model.
    var destination: String { get }
    var model: String { get }
    /// The kinds of text that leave the device, each named.
    var whatIsSent: [String] { get }
    var statedEstimateUSD: Double? { get }
    /// The most the run can cost; the run stops itself there.
    var statedMaximumUSD: Double? { get }
    /// When the prices were taken (`ModelPrice.takenOn`), or nil when there are none.
    var pricesTakenOn: Date? { get }
    /// A fingerprint of exactly what the plan sends (`PlanDigest.of`). An approval holds only for that text.
    var digest: String { get }
}

public enum PlanDigest {
    /// SHA-256 of the text's UTF-8 bytes, in lower-case hex.
    public static func of(_ text: String) -> String { of(Data(text.utf8)) }
    /// The same for what is not text, such as a recording.
    public static func of(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

/// How much of a plan the person said yes to.
public enum ApprovedAmount: Sendable, Equatable {
    /// The amount they typed or picked (what `AmountRange.amount(from:)` returned).
    case upTo(Double)
    /// Everything the plan says it could cost, as far as their limits allow. Only where the screen says that amount and the yes is to it.
    case planMaximum
}

/// The person's yes to one plan, up to one amount, for one run. Make it only where they said yes, or from the standing approval they gave earlier.
///
/// Nothing in it can be changed afterwards, and copies are the same yes: once a run has started with one of them, none of them starts another.
public struct PlanApproval<Plan: SpendPlan>: Sendable {
    public let plan: Plan
    /// The most the run may spend.
    public let ceilingUSD: Double
    public let approvedAt: Date
    /// The person raised their limit for one run, for this run alone.
    public let raisedRunLimit: Bool
    /// Nobody was asked: the yes came from the standing approval.
    public let isStanding: Bool
    private let use = SingleUse()

    /// The person's yes to `amount`, checked here again.
    public init(plan: Plan, amount: ApprovedAmount, limits: SpendingLimits, monthUsed: Double?, raise: RunLimitRaise = .notOffered, approvedAt: Date = Date()) throws(AmountProblem) {
        let range = try AmountRange.forPlan(maximum: plan.statedMaximumUSD, estimate: plan.statedEstimateUSD, monthUsed: monthUsed, limits: limits, raise: raise).get()
        self.plan = plan
        self.ceilingUSD = switch amount {
        case .upTo(let usd): try range.validate(usd).get()
        case .planMaximum: range.ceiling
        }
        self.approvedAt = approvedAt
        self.raisedRunLimit = raise.isPicked
        self.isStanding = false
    }

    /// Goes ahead without asking, under the standing approval the person gave. Their spending limits hold too: a plan expected to cost more than they leave is not covered, and is asked like
    /// any other.
    public init(plan: Plan, standing: StandingApproval, limits: SpendingLimits, monthUsed: Double?, approvedAt: Date = Date()) throws(StandingApproval.Problem) {
        let covered = try standing.ceiling(estimate: plan.statedEstimateUSD, maximum: plan.statedMaximumUSD, monthUsed: monthUsed).get()
        let range: AmountRange
        switch AmountRange.forPlan(maximum: plan.statedMaximumUSD, estimate: plan.statedEstimateUSD, monthUsed: monthUsed, limits: limits) {
        case .success(let r): range = r
        case .failure(let problem): throw .limits(problem)
        }
        if let limit = range.limitedBy, let estimate = plan.statedEstimateUSD, !fits(estimate, in: range.ceiling) { throw .limits(.aboveLimit(limit, allowed: range.ceiling)) }
        self.plan = plan
        self.ceilingUSD = min(covered, range.ceiling)
        self.approvedAt = approvedAt
        self.raisedRunLimit = false
        self.isStanding = true
    }

    /// Uses the yes, once, for what is about to be sent, and gives the run its meter.
    ///
    /// `text` is what is about to be sent, the same text the plan's digest was made from: it is checked here against the plan, with the service and the model. `limits` are the person's limits now:
    /// a run limit they lowered since the yes lowers this run too, unless they raised it for this run. A yes that came from a standing approval also needs `standing`, the approval as it is
    /// now: if it was taken back the run does not start, and its month amount holds through the run like a limit. When a run is refused, the yes is not used up.
    public func startRun(sending text: String, to destination: String, model: String, limits: SpendingLimits, standing: StandingApproval? = nil, ledger: MonthlySpendLedger) throws(RunRefusal) -> RunMeter {
        try start(PlanDigest.of(text), destination, model, limits, standing, ledger)
    }

    /// The same for a plan that sends something other than text, whose digest was made with `PlanDigest.of(data)`.
    public func startRun(sending data: Data, to destination: String, model: String, limits: SpendingLimits, standing: StandingApproval? = nil, ledger: MonthlySpendLedger) throws(RunRefusal) -> RunMeter {
        try start(PlanDigest.of(data), destination, model, limits, standing, ledger)
    }

    private func start(_ digest: String, _ destination: String, _ model: String, _ limits: SpendingLimits, _ standing: StandingApproval?, _ ledger: MonthlySpendLedger) throws(RunRefusal) -> RunMeter {
        guard digest == plan.digest, destination == plan.destination, model == plan.model else { throw .planChanged }
        var ceiling = raisedRunLimit ? ceilingUSD : min(ceilingUSD, limits.runCap ?? ceilingUSD)
        var month = limits.monthCap
        if isStanding {
            guard let standing else { throw .standingWithdrawn }
            switch standing.ceiling(estimate: plan.statedEstimateUSD, maximum: plan.statedMaximumUSD, monthUsed: ledger.spent()) {
            case .success(let now): ceiling = min(ceiling, now)
            case .failure(let problem): throw .standingDoesNotCover(problem)
            }
            if let own = standing.perMonthUSD.map(usableCap) { month = min(month ?? own, own) }
        }
        guard use.take() else { throw .alreadyUsed }
        return RunMeter(ceilingUSD: ceiling, monthLimitUSD: month, ledger: ledger)
    }

    /// A run has started with this yes.
    public var isUsed: Bool { use.isTaken }
}

/// Why a yes does not start a run. In every case the person is asked again.
public enum RunRefusal: Error, Sendable, Equatable {
    /// What is about to be sent, where to, or the model is not what the person said yes to.
    case planChanged
    /// The yes was for one run, and that run has started.
    case alreadyUsed
    /// The yes came from a standing approval, and there is none now (or `standing` was not given).
    case standingWithdrawn
    /// The yes came from a standing approval that does not cover the plan now: it was lowered, or other runs have used the month since.
    case standingDoesNotCover(StandingApproval.Problem)
}

/// Equal means the same yes, not two that look alike.
extension PlanApproval: Equatable {
    public static func == (a: PlanApproval, b: PlanApproval) -> Bool { a.use === b.use }
}

private final class SingleUse: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false
    func take() -> Bool { lock.withLock { defer { taken = true }; return !taken } }
    var isTaken: Bool { lock.withLock { taken } }
}
