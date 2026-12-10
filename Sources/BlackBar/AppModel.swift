import AppKit
import Foundation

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
            if notifyStatusChanges {
                Task { await Notifications.shared.requestAuthorizationIfNeeded() }
            }
        }
    }

    @Published var notifyJobFinished: Bool {
        didSet {
            defaults.set(notifyJobFinished, forKey: DefaultsKey.notifyJobFinished)
            if notifyJobFinished {
                Task { await Notifications.shared.requestAuthorizationIfNeeded() }
            }
        }
    }

    @Published var notifyIncidents: Bool {
        didSet {
            defaults.set(notifyIncidents, forKey: DefaultsKey.notifyIncidents)
            if notifyIncidents {
                Task { await Notifications.shared.requestAuthorizationIfNeeded() }
            }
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
    private let keychain: Keychain
    private var loginWindow: BlacksmithLoginWindowController?
    private var cachedCookieHeader: String?
    private var sessionGeneration = 0
    // Tests replace the live dashboard calls. Production leaves these nil.
    var dashboardSession: URLSession = .shared
    var usageLoader: ((String, String, String) async throws -> BlacksmithUsage)?
    var userLoader: ((String) async throws -> BlacksmithUser)?
    var statusLoader: (() async throws -> BlacksmithStatus)?

    init(
        defaults: UserDefaults = .standard,
        keychain: Keychain = Keychain(service: "com.steipete.blackbar"),
        loadsStoredAuth: Bool = true
    ) {
        self.defaults = defaults
        self.keychain = keychain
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
            launchAtLoginEnabled = LaunchAtLoginManager.isEnabled
            defaults.set(launchAtLoginEnabled, forKey: DefaultsKey.launchAtLoginEnabled)
        }
        updateLaunchAtLogin(enabled: launchAtLoginEnabled)
        if loadsStoredAuth {
            Task { await loadAuthState() }
        }
    }

    func refresh() async {
        let generation = sessionGeneration
        isRefreshing = true
        defer {
            if generation == sessionGeneration {
                isRefreshing = false
            }
        }

        do {
            let cookieHeader = try currentCookieHeader()
            guard refreshStillCurrent(generation) else { return }
            let client = BlacksmithDashboardClient(cookieHeader: cookieHeader, session: dashboardSession)
            async let loadedStatus = loadStatus()
            async let loadedUsage = loadUsage(cookieHeader: cookieHeader, client: client)
            let newUsage = try await loadedUsage
            let newStatus: BlacksmithStatus
            let statusError: String?
            do {
                newStatus = try await loadedStatus
                statusError = nil
            } catch {
                newStatus = snapshot.status
                statusError = "Status unavailable: \(Self.errorMessage(error))"
            }

            guard refreshStillCurrent(generation) else { return }
            let newSnapshot = DashboardSnapshot(
                status: newStatus,
                usage: newUsage,
                refreshedAt: Date(),
                error: statusError
            )
            apply(newSnapshot)
            await refreshViewer(cookieHeader: cookieHeader, client: client, generation: generation)
        } catch {
            guard generation == sessionGeneration else { return }
            let failed = DashboardSnapshot(
                status: snapshot.status,
                usage: snapshot.usage,
                refreshedAt: Date(),
                error: Self.errorMessage(error)
            )
            apply(failed)
        }
    }

    func loginWithGitHub() {
        let controller = BlacksmithLoginWindowController(owner: owner) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.loginWindow = nil
                switch result {
                case let .success(cookieHeader):
                    do {
                        try self.keychain.set(cookieHeader, account: "blacksmith-cookie")
                        self.cachedCookieHeader = cookieHeader
                        self.authState = .connected(login: nil)
                        await self.refresh()
                    } catch {
                        self.snapshot = self.snapshot.with(error: Self.errorMessage(error))
                    }
                case let .failure(error):
                    self.snapshot = self.snapshot.with(error: Self.errorMessage(error))
                }
            }
        }
        loginWindow = controller
        controller.showWindow(nil)
    }

    func signOut() {
        sessionGeneration += 1
        cachedCookieHeader = nil
        try? keychain.delete(account: "blacksmith-cookie")
        authState = .disconnected
        isRefreshing = false
        apply(.empty.with(error: "Blacksmith disconnected"))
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

    private func refreshStillCurrent(_ generation: Int) -> Bool {
        generation == sessionGeneration && hasStoredCookie
    }

    private var hasStoredCookie: Bool {
        if let cachedCookieHeader, !cachedCookieHeader.isEmpty {
            return true
        }
        if let cookieHeader = try? keychain.get(account: "blacksmith-cookie"), !cookieHeader.isEmpty {
            return true
        }
        return false
    }

    private func loadUsage(cookieHeader: String, client: BlacksmithDashboardClient) async throws -> BlacksmithUsage {
        if let usageLoader {
            return try await usageLoader(cookieHeader, owner, repoFilter)
        }
        return try await client.fetchUsage(owner: owner, repoFilter: repoFilter)
    }

    private func loadUser(cookieHeader: String, client: BlacksmithDashboardClient) async throws -> BlacksmithUser {
        if let userLoader {
            return try await userLoader(cookieHeader)
        }
        return try await client.fetchUser()
    }

    private func loadStatus() async throws -> BlacksmithStatus {
        if let statusLoader {
            return try await statusLoader()
        }
        return try await BlacksmithStatusClient.fetch(session: dashboardSession)
    }

    private func refreshViewer(cookieHeader: String, client: BlacksmithDashboardClient, generation: Int) async {
        guard refreshStillCurrent(generation) else { return }
        do {
            let user = try await loadUser(cookieHeader: cookieHeader, client: client)
            guard refreshStillCurrent(generation) else { return }
            authState = .connected(login: user.name ?? user.email)
        } catch {
            guard refreshStillCurrent(generation) else { return }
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
        if newSnapshot.usage.historyVCPU.isEmpty {
            history.append(max(0, newSnapshot.usage.activeVCPU))
        } else {
            history = Array(newSnapshot.usage.historyVCPU.suffix(48))
        }
        if history.count > 48 {
            history.removeFirst(history.count - 48)
        }
        defaults.set(history, forKey: DefaultsKey.history)
        emitNotifications(previous: previousSnapshot, current: newSnapshot)
        onSnapshotChange?()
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
            case let .keyNotFound(key, _):
                return "Missing API field: \(key.stringValue)"
            case let .typeMismatch(_, context), let .valueNotFound(_, context), let .dataCorrupted(context):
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
        case let .connected(login):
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

    var errorDescription: String? {
        switch self {
        case .missingCookie:
            "Login to Blacksmith with GitHub."
        }
    }
}
