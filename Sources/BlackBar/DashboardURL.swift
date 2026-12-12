import Foundation

enum DashboardURL {
    static func blacksmithWorkflows(owner: String) -> URL? {
        guard let owner = pathSegment(owner) else { return nil }
        return URL(string: "https://app.blacksmith.sh/\(owner)/runs/workflows")
    }

    static func githubLogin(organization: String) -> URL? {
        guard let redirect = blacksmithWorkflows(owner: organization)?.absoluteString else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "dashboardbackend.blacksmith.sh"
        components.path = "/login/github"
        components.queryItems = [URLQueryItem(name: "redirect", value: redirect)]
        // Form-style query decoders treat an unescaped plus as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    static func gitHubActions(owner: String, repository: String) -> URL? {
        guard let owner = pathSegment(owner) else { return nil }
        let trimmedRepository = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRepository.isEmpty else {
            return URL(string: "https://github.com/orgs/\(owner)/actions")
        }
        guard let repository = pathSegment(trimmedRepository) else { return nil }
        return URL(string: "https://github.com/\(owner)/\(repository)/actions")
    }

    private static func pathSegment(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return trimmed.addingPercentEncoding(withAllowedCharacters: allowed)
    }
}
