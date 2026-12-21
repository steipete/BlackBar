import Foundation

enum BlacksmithStatusClient {
    static func fetch(session: URLSession = .shared) async throws -> BlacksmithStatus {
        let url = URL(string: "https://status.blacksmith.sh/summary.json")!
        let (data, response) = try await session.data(from: url)
        try HTTP.validate(response: response, data: data)
        let summary = try JSONDecoder().decode(StatusSummaryResponse.self, from: data)
        return BlacksmithStatus(
            pageStatus: summary.page.status,
            incidents: summary.activeIncidents,
            maintenances: summary.activeMaintenances
        )
    }
}

private struct StatusSummaryResponse: Decodable {
    var page: StatusPage
    var activeIncidents: [StatusEvent]
    var activeMaintenances: [StatusEvent]

    enum CodingKeys: String, CodingKey {
        case page
        case activeIncidents
        case activeMaintenances
        case active_incidents
        case active_maintenances
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        page = try container.decode(StatusPage.self, forKey: .page)
        activeIncidents = try container.decodeIfPresent([StatusEvent].self, forKey: .activeIncidents)
            ?? container.decodeIfPresent([StatusEvent].self, forKey: .active_incidents)
            ?? []
        activeMaintenances = try container.decodeIfPresent([StatusEvent].self, forKey: .activeMaintenances)
            ?? container.decodeIfPresent([StatusEvent].self, forKey: .active_maintenances)
            ?? []
    }
}

private struct StatusPage: Decodable {
    var status: String
}
