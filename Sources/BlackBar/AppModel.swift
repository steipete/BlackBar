import AppKit
import Foundation
import WebKit

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var snapshot = DashboardSnapshot.empty
    @Published var history: [Int] = []
    @Published var isRefreshing = false
    @Published var authState = AuthState.disconnected
    @Published var owner: String {
        didSet { defaults.set(owner, forKey: DefaultsKey.owner) }
    }
    @Published var repoFilter: String {
        didSet { defaults.set(repoFilter, forKey: DefaultsKey.repoFilter) }
    }
    @Published var pollInterval: TimeInterval {
        didSet {
            defaults.set(pollInterval, forKey: DefaultsKey.pollInterval)
            onPollIntervalChange?(pollInterval)
        }
    }
    @Published var notifyStatusChanges: Bool {
        didSet {
            defaults.set(notifyStatusChanges, forKey: DefaultsKey.notifyStatusChanges)
            requestNotificationsIfEnabled(notifyStatusChanges)
        }
    }
    @Published var notifyJobFinished: Bool {
        didSet {
            defaults.set(notifyJobFinished, forKey: DefaultsKey.notifyJobFinished)
            requestNotificationsIfEnabled(notifyJobFinished)
        }
    }
    @Published var notifyIncidents: Bool {
        didSet {
            defaults.set(notifyIncidents, forKey: DefaultsKey.notifyIncidents)
            requestNotificationsIfEnabled(notifyIncidents)
        }
    }
    @Published var launchAtLoginEnabled: Bool {
        didSet {
            defaults.set(launchAtLoginEnabled, forKey: DefaultsKey.launchAtLoginEnabled)
            updateLaunchAtLogin(enabled: launchAtLoginEnabled)
        }
    }

    var onSnapshotChange: (() -> Void)?
    var onPollIntervalChange: ((TimeInterval) -> Void)?

    private let defaults: UserDefaults
    private let keychain: any CookieStorage
    private let session: URLSession
    private let websiteDataStore: WKWebsiteDataStore
    private var sessionGeneration = 0
    private var loginWindow: BlacksmithLoginWindowController?
    private var cachedCookieHeader: String?

    init(
        defaults: UserDefaults = .standard,
        keychain: any CookieStorage = Keychain(service: "com.steipete.blackbar"),
        session: URLSession = .shared,
        websiteDataStore: WKWebsiteDataStore = .default(),
        startServices: Bool = true
    ) {
        self.defaults = defaults
        self.keychain = keychain
        self.session = session
        self.websiteDataStore = websiteDataStore
        owner = defaults.string(forKey: DefaultsKey.owner) ?? "openclaw"
        repoFilter = defaults.string(forKey: DefaultsKey.repoFilter) ?? ""
        let interval = defaults.double(forKey: DefaultsKey.pollInterval)
        pollInterval = interval > 0 ? interval : 60
        history = defaults.array(forKey: DefaultsKey.history) as? [Int] ?? []
        notifyStatusChanges = defaults.bool(forKey: DefaultsKey.notifyStatusChanges)
        notifyJobFinished = defaults.bool(forKey: DefaultsKey.notifyJobFinished)
        notifyIncidents = defaults.bool(forKey: DefaultsKey.notifyIncidents)
        if let savedLaunchAtLogin = defaults.object(forKey: DefaultsKey.launchAtLoginEnabled) as? Bool {
            launchAtLoginEnabled = savedLaunchAtLogin
        } else {
            launchAtLoginEnabled = startServices ? LaunchAtLoginManager.isEnabled : false
            defaults.set(launchAtLoginEnabled, forKey: DefaultsKey.launchAtLoginEnabled)
        }
        if startServices {
            updateLaunchAtLogin(enabled: launchAtLoginEnabled)
            Task { await loadAuthState() }
        }
    }

    func refresh() async {
        let generation = sessionGeneration
        isRefreshing = true
        defer {
            if generation == sessionGeneration { isRefreshing = false }
        }

        async let publicStatus: Void = refreshStatus(generation: generation)
        do {
            let client = try BlacksmithDashboardClient(cookieHeader: currentCookieHeader(), session: session)
            let usage = try await client.fetchUsage(owner: owner, repoFilter: repoFilter)
            guard generation == sessionGeneration else { return }
            recordHistory(usage)
            var updated = snapshot
            updated.usage = usage
            updated.dashboardError = nil
            updated.refreshedAt = Date()
            apply(updated)
            await refreshViewer(client: client, generation: generation)
        } catch {
            guard generation == sessionGeneration else { return }
            apply(snapshot.with(error: Self.errorMessage(error)))
        }
        await publicStatus
    }

    private func refreshStatus(generation: Int) async {
        do {
            let status = try await BlacksmithStatusClient.fetch(session: session)
            guard generation == sessionGeneration else { return }
            var updated = snapshot
            updated.status = status
            updated.statusError = nil
            updated.refreshedAt = Date()
            apply(updated)
        } catch {
            guard generation == sessionGeneration else { return }
            var updated = snapshot
            updated.statusError = "Status unavailable: \(Self.errorMessage(error))"
            apply(updated)
        }
    }

    func loginWithGitHub() {
        sessionGeneration += 1
        let generation = sessionGeneration
        isRefreshing = false
        loginWindow?.close()
        let controller = BlacksmithLoginWindowController(owner: owner) { [weak self] result in
            Task { @MainActor in
                guard let self, generation == self.sessionGeneration else { return }
                self.loginWindow = nil
                switch result {
                case .success(let cookieHeader):
                    do {
                        try self.establishSession(cookieHeader: cookieHeader)
                        await self.refresh()
                    } catch {
                        self.snapshot = self.snapshot.with(error: Self.errorMessage(error))
                    }
                case .failure(let error):
                    self.snapshot = self.snapshot.with(error: Self.errorMessage(error))
                }
            }
        }
        loginWindow = controller
        controller.showWindow(nil)
    }

    func establishSession(cookieHeader: String) throws {
        try keychain.set(cookieHeader, account: "blacksmith-cookie")
        sessionGeneration += 1
        isRefreshing = false
        cachedCookieHeader = cookieHeader
        authState = .connected(login: nil)
    }

    func signOut() {
        sessionGeneration += 1
        loginWindow?.close()
        loginWindow = nil
        isRefreshing = false
        cachedCookieHeader = nil
        try? keychain.delete(account: "blacksmith-cookie")
        authState = .disconnected
        history = []
        defaults.removeObject(forKey: DefaultsKey.history)
        var disconnected = snapshot.with(error: "Blacksmith disconnected")
        disconnected.usage = DashboardSnapshot.empty.usage
        apply(disconnected)
        Task { await BlacksmithCookies.remove(from: websiteDataStore) }
    }

    func openBlacksmith() {
        guard let url = DashboardURL.blacksmithWorkflows(owner: owner) else { return }
        NSWorkspace.shared.open(url)
    }

    func openBlacksmithStatus() {
        NSWorkspace.shared.open(URL(string: "https://status.blacksmith.sh/")!)
    }

    func openGitHubActions() {
        guard let url = DashboardURL.gitHubActions(owner: owner, repository: repoFilter) else { return }
        NSWorkspace.shared.open(url)
    }

    private func currentCookieHeader() throws -> String {
        if let cachedCookieHeader, !cachedCookieHeader.isEmpty {
            return cachedCookieHeader
        }
        if let cookieHeader = try keychain.get(account: "blacksmith-cookie"), !cookieHeader.isEmpty {
            cachedCookieHeader = cookieHeader
            return cookieHeader
        }
        throw AppError.missingCookie
    }

    private func refreshViewer(client: BlacksmithDashboardClient, generation: Int) async {
        do {
            let user = try await client.fetchUser()
            guard generation == sessionGeneration else { return }
            authState = .connected(login: user.name ?? user.email)
        } catch {
            guard generation == sessionGeneration else { return }
            authState = .connected(login: nil)
        }
    }

    private func loadAuthState() async {
        do {
            _ = try currentCookieHeader()
            authState = .connected(login: nil)
        } catch {
            authState = .disconnected
        }
    }

    private func apply(_ newSnapshot: DashboardSnapshot) {
        let previousSnapshot = snapshot
        snapshot = newSnapshot
        emitNotifications(previous: previousSnapshot, current: newSnapshot)
        onSnapshotChange?()
    }

    private func recordHistory(_ usage: BlacksmithUsage) {
        if usage.historySamples.isEmpty {
            history.append(max(0, usage.activeVCPU))
            history = Array(history.suffix(48))
        } else {
            history = usage.historySamples.suffix(48).map(\.total.vcpus)
        }
        defaults.set(history, forKey: DefaultsKey.history)
    }

    private func emitNotifications(previous: DashboardSnapshot, current: DashboardSnapshot) {
        let preferences = NotificationPreferences(
            statusChanges: notifyStatusChanges,
            jobFinished: notifyJobFinished,
            incidents: notifyIncidents
        )
        for event in NotificationPlanner.events(previous: previous, current: current, preferences: preferences) {
            Task { await Notifications.shared.post(event) }
        }
    }

    private func requestNotificationsIfEnabled(_ enabled: Bool) {
        if enabled { Task { await Notifications.shared.requestAuthorizationIfNeeded() } }
    }

    private func updateLaunchAtLogin(enabled: Bool) {
        do {
            try LaunchAtLoginManager.setEnabled(enabled)
        } catch {
            snapshot = snapshot.with(error: "Launch at login: \(Self.errorMessage(error))")
        }
    }

    private static func errorMessage(_ error: Error) -> String {
        if let decodingError = error as? DecodingError {
            switch decodingError {
            case .keyNotFound(let key, _):
                return "Missing API field: \(key.stringValue)"
            case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
                return context.debugDescription
            @unknown default:
                return decodingError.localizedDescription
            }
        }
        return error.localizedDescription
    }

}

enum AuthState: Equatable {
    case disconnected
    case connected(login: String?)

    var label: String {
        switch self {
        case .disconnected:
            "Blacksmith disconnected"
        case .connected(let login):
            login.map { "Blacksmith \($0)" } ?? "Blacksmith connected"
        }
    }
}

enum DefaultsKey {
    static let owner = "owner"
    static let repoFilter = "repoFilter"
    static let pollInterval = "pollInterval"
    static let history = "history"
    static let notifyStatusChanges = "notifyStatusChanges"
    static let notifyJobFinished = "notifyJobFinished"
    static let notifyIncidents = "notifyIncidents"
    static let launchAtLoginEnabled = "launchAtLoginEnabled"
}

enum AppError: LocalizedError {
    case missingCookie
    case missingOrganization
    case blankRepository

    var errorDescription: String? {
        switch self {
        case .blankRepository:
            "Enter a repository name or clear the filter to show all jobs."
        case .missingOrganization:
            "Enter a GitHub organization to refresh usage."
        case .missingCookie:
            "Login to Blacksmith with GitHub."
        }
    }
}
