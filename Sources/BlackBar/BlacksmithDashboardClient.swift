import Foundation

struct BlacksmithDashboardClient {
    private static let jobDisplayLimit = 20
    private let baseURL = URL(string: "https://dashboardbackend.blacksmith.sh/api")!
    private let cookieHeader: String
    private let session: URLSession
    private static let fractionalISO8601 = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeSecondISO8601 = Date.ISO8601FormatStyle()

    init(cookieHeader: String, session: URLSession = .shared) {
        self.cookieHeader = cookieHeader
        self.session = session
    }

    func fetchUser() async throws -> BlacksmithUser {
        let data = try await request(url: baseURL.appending(path: "user"))
        return try JSONDecoder().decode(BlacksmithUser.self, from: data)
    }

    func fetchUsage(owner: String, repoFilter: String) async throws -> BlacksmithUsage {
        let owner = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !owner.isEmpty else { throw AppError.missingOrganization }
        let repoNeedle = repoFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard repoFilter.isEmpty || !repoNeedle.isEmpty else { throw AppError.blankRepository }
        let end = Date()
        let historyStart = end.addingTimeInterval(-24 * 60 * 60)

        async let currentCoreUsage = fetchCurrentCoreUsage(owner: owner)
        async let coreUsageSamples = fetchCoreUsageTimeseries(owner: owner, start: historyStart, end: end)
        // The histogram endpoint is org-wide, so hide it when the rest of the view is repo-scoped.
        async let workflowDistribution: [WorkflowRunDistributionBucket] = repoNeedle.isEmpty
            ? fetchWorkflowRunDistribution(owner: owner, start: historyStart, end: end)
            : []
        let core = try await currentCoreUsage
        let samples = (try? await coreUsageSamples) ?? []
        let distribution = (try? await workflowDistribution) ?? []

        let start = end.addingTimeInterval(-12 * 60 * 60)
        let jobData = try await metrics(
            owner: owner, path: "actions/jobs/runs", start: start, end: end,
            option: URLQueryItem(name: "limit", value: "200")
        )
        let jobs = try Self.decodeJobRuns(from: jobData)
        let relevantJobs = jobs.filter { job in
            guard !repoNeedle.isEmpty else { return true }
            let repo = job.repositoryName.lowercased()
            return repo == repoNeedle || repo.hasSuffix("/\(repoNeedle)")
        }

        let active = relevantJobs.filter { $0.status.normalizedRunStatus == "in_progress" }
        let statusCounts = Dictionary(grouping: relevantJobs, by: { $0.status.normalizedRunStatus })
            .mapValues(\.count)
        let runnerTypes = Array(Set(relevantJobs.compactMap(\.runnerType))).sorted()
        let activeRuns = active.prefix(Self.jobDisplayLimit).map(Self.workflowRun)
        let recentJobs = relevantJobs.prefix(Self.jobDisplayLimit).map(Self.workflowRun)

        return BlacksmithUsage(
            activeVCPU: core.total.vcpus,
            activeJobs: core.total.jobs,
            queuedJobs: statusCounts["queued", default: 0],
            runs: activeRuns,
            recentJobs: recentJobs,
            fetchedJobs: relevantJobs.count,
            statusCounts: statusCounts,
            runnerTypes: runnerTypes,
            historySamples: samples,
            workflowDistribution: distribution,
            platformUsage: core.platformUsage
        )
    }

    static func decodeJobRuns(from data: Data) throws -> [BlacksmithJobRun] {
        try JSONDecoder().decode([BlacksmithJobRun].self, from: data)
    }

    private static func workflowRun(from job: BlacksmithJobRun) -> WorkflowRunUsage {
        WorkflowRunUsage(
            id: job.id,
            repository: job.repositoryName,
            title: job.name,
            workflowName: job.workflowName,
            url: job.githubURL,
            activeVCPU: job.vcpu,
            status: job.status,
            branchName: job.branchName,
            runnerType: job.runnerType,
            runnerName: job.runnerName,
            actorLogin: job.actor?.login,
            pullRequestNumber: job.pullRequest?.number,
            commitSHA: job.headCommit?.sha,
            commitMessage: job.headCommit?.message,
            startedAt: Self.date(from: job.startedAt),
            updatedAt: Self.date(from: job.updatedAt),
            durationSeconds: job.durationSeconds
        )
    }

    private func request(url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://app.blacksmith.sh", forHTTPHeaderField: "Origin")
        request.setValue("https://app.blacksmith.sh/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        try HTTP.validate(response: response, data: data)
        return data
    }

    private func metricsURL(owner: String, path: String) -> URL {
        baseURL.appending(path: "user/github/orgs").appending(component: owner).appending(path: "metrics/\(path)")
    }

    private func metrics(owner: String, path: String, start: Date, end: Date, option: URLQueryItem) async throws -> Data {
        let url = metricsURL(owner: owner, path: path).appending(queryItems: [
            URLQueryItem(name: "start_date", value: start.formatted(Self.fractionalISO8601)),
            URLQueryItem(name: "end_date", value: end.formatted(Self.fractionalISO8601)),
            option
        ])
        return try await request(url: url)
    }

    private func fetchCurrentCoreUsage(owner: String) async throws -> CoreUsageHistorySample {
        let data = try await request(url: metricsURL(owner: owner, path: "core-usage/current"))
        return try CoreUsagePayloadDecoder.currentSnapshot(from: data)
    }

    private func fetchCoreUsageTimeseries(owner: String, start: Date, end: Date) async throws -> [CoreUsageHistorySample] {
        let data = try await metrics(
            owner: owner, path: "core-usage/timeseries", start: start, end: end,
            option: URLQueryItem(name: "window_size", value: "15")
        )
        return try CoreUsagePayloadDecoder.timeseriesSnapshots(from: data)
    }

    private func fetchWorkflowRunDistribution(owner: String, start: Date, end: Date) async throws -> [WorkflowRunDistributionBucket] {
        let data = try await metrics(
            owner: owner, path: "actions/workflows/runs/histogram", start: start, end: end,
            option: URLQueryItem(name: "bucket_count", value: "24")
        )
        return try WorkflowRunHistogramDecoder.buckets(from: data)
    }

    fileprivate static func date(from string: String?) -> Date? {
        guard let string else { return nil }
        return (try? Self.fractionalISO8601.parse(string))
            ?? (try? Self.wholeSecondISO8601.parse(string))
    }
}

enum CoreUsagePayloadDecoder {
    static func currentSnapshot(from data: Data) throws -> CoreUsageHistorySample {
        guard !isEmptyOrNull(data) else { return .empty }
        let response = try JSONDecoder().decode(CoreUsageCurrentResponse.self, from: data)
        return response.currentUsage ?? .empty
    }

    static func timeseriesSnapshots(from data: Data) throws -> [CoreUsageHistorySample] {
        guard !isEmptyOrNull(data) else { return [] }
        let response = try JSONDecoder().decode(CoreUsageTimeseriesResponse.self, from: data)
        return (response.timeseries ?? []).map { $0.usage ?? .empty }
    }

    fileprivate static func isEmptyOrNull(_ data: Data) -> Bool {
        data.isEmpty || String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "null"
    }
}

enum WorkflowRunHistogramDecoder {
    static func buckets(from data: Data) throws -> [WorkflowRunDistributionBucket] {
        guard !CoreUsagePayloadDecoder.isEmptyOrNull(data) else { return [] }
        let response = try JSONDecoder().decode(WorkflowRunHistogramResponse.self, from: data)
        return (response.buckets ?? []).compactMap { bucket in
            guard let start = BlacksmithDashboardClient.date(from: bucket.start),
                  BlacksmithDashboardClient.date(from: bucket.end) != nil
            else { return nil }
            return WorkflowRunDistributionBucket(
                start: start,
                successCount: bucket.successCount,
                failureCount: bucket.failureCount,
                cancelledCount: bucket.cancelledCount,
                inProgressCount: bucket.inProgressCount,
                queuedCount: bucket.queuedCount,
                avgDurationSeconds: bucket.avgDurationSeconds,
                runsWithDuration: bucket.runsWithDuration
            )
        }
    }
}

private struct CoreUsageCurrentResponse: Decodable {
    var currentUsage: CoreUsageHistorySample?

    enum CodingKeys: String, CodingKey {
        case currentUsage = "current_usage"
    }
}

private struct WorkflowRunHistogramResponse: Decodable {
    var buckets: [WorkflowRunHistogramBucket]?
}

private struct WorkflowRunHistogramBucket: Decodable {
    var start: String
    var end: String
    var successCount: Int
    var failureCount: Int
    var cancelledCount: Int
    var inProgressCount: Int
    var queuedCount: Int
    var avgDurationSeconds: Double?
    var runsWithDuration: Int

    enum CodingKeys: String, CodingKey {
        case start
        case end
        case successCount = "success_count"
        case failureCount = "failure_count"
        case cancelledCount = "cancelled_count"
        case inProgressCount = "in_progress_count"
        case queuedCount = "queued_count"
        case avgDurationSeconds = "avg_duration_seconds"
        case runsWithDuration = "runs_with_duration"
    }
}

private struct CoreUsageTimeseriesResponse: Decodable {
    var timeseries: [Point]?

    struct Point: Decodable {
        var usage: CoreUsageHistorySample?
    }
}

extension CoreUsageHistorySample: Decodable {
    private enum CodingKeys: String, CodingKey {
        case amd64, arm64, macos
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        amd64 = try container.decodeIfPresent(CoreUsage.self, forKey: .amd64) ?? .zero
        arm64 = try container.decodeIfPresent(CoreUsage.self, forKey: .arm64) ?? .zero
        macos = try container.decodeIfPresent(CoreUsage.self, forKey: .macos) ?? .zero
    }
}

struct BlacksmithUser: Decodable {
    var name: String?
    var email: String?
}

struct BlacksmithJobRun: Decodable {
    var id: Int64
    var name: String
    var status: String
    var workflowName: String
    var repositoryName: String
    var githubURL: String
    var runnerType: String?
    var branchName: String?
    var runnerName: String?
    var actor: BlacksmithActor?
    var pullRequest: BlacksmithPullRequest?
    var headCommit: BlacksmithHeadCommit?
    var startedAt: String?
    var updatedAt: String?
    var durationSeconds: Int?

    var vcpu: Int {
        RunnerLabel.vcpu(from: runnerType ?? "")
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case status
        case workflowName = "workflow_name"
        case repositoryName = "repository_name"
        case githubURL = "github_url"
        case runnerType = "runner_type"
        case branchName = "branch_name"
        case runnerName = "runner_name"
        case actor
        case pullRequest = "pull_request"
        case headCommit = "head_commit"
        case startedAt = "started_at"
        case updatedAt = "updated_at"
        case durationSeconds = "duration_seconds"
    }
}

struct BlacksmithActor: Decodable {
    var login: String?
}

struct BlacksmithPullRequest: Decodable {
    var number: Int?
}

struct BlacksmithHeadCommit: Decodable {
    var sha: String?
    var message: String?
}

enum RunnerLabel {
    static func vcpu(from label: String) -> Int {
        let lower = label.lowercased()
        guard let range = lower.range(of: #"(\d+)vcpu"#, options: .regularExpression) else {
            return lower.contains("blacksmith") ? 2 : 0
        }
        let digits = lower[range].prefix { $0.isNumber }
        return Int(digits) ?? 0
    }
}
