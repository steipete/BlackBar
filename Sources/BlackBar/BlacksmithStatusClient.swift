import Foundation

enum BlacksmithStatusClient {
    static func fetch(session: URLSession = .shared) async throws -> BlacksmithStatus {
        let url = URL(string: "https://status.blacksmith.sh/api/v2/summary.json")!
        let (data, response) = try await session.data(from: url)
        try HTTP.validate(response: response, data: data)
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> BlacksmithStatus {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let summary = try decoder.decode(StatusSummaryResponse.self, from: data)
        let pageStatus = switch summary.status.indicator {
        case "none": summary.components.contains { $0.status != "operational" } ? "DEGRADED" : "UP"
        case "minor": "DEGRADED"
        case "major", "critical": "DOWN"
        case "maintenance": "MAINT"
        default: "UNKNOWN"
        }
        return BlacksmithStatus(
            pageStatus: pageStatus,
            incidents: (summary.incidents ?? []).filter { $0.status != "resolved" && $0.status != "postmortem" },
            maintenances: (summary.scheduledMaintenances ?? []).filter { $0.status != "completed" }
        )
    }
}

private struct StatusSummaryResponse: Decodable {
    struct Status: Decodable {
        let indicator: String
    }

    struct Component: Decodable {
        let status: String
    }

    let status: Status
    let components: [Component]
    let incidents: [StatusEvent]?
    let scheduledMaintenances: [StatusEvent]?
}
