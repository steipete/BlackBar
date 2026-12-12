import Foundation
import Testing
import WebKit
@testable import BlackBar

@Suite("Authentication boundaries", .serialized)
@MainActor
struct AuthenticationTests {
    @Test(arguments: ["core-usage/current", "/api/user"], [200, 503])
    func delayedResponsesDoNotReconnectAfterSignOut(pausedPath: String, responseStatus: Int) async throws {
        let suite = "BlackBarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TestCookieStorage()
        let gate = ResponseGate(path: pausedPath, responseStatus: responseStatus)
        AuthenticationProtocol.gate = gate
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuthenticationProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let model = AppModel(defaults: defaults, keychain: store, session: session,
                             websiteDataStore: .nonPersistent(), startServices: false)
        let refresh = Task { await model.refresh() }
        for _ in 0..<100 where !gate.hasPaused {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(gate.hasPaused)
        model.signOut()
        gate.release()
        await refresh.value
        #expect(model.authState == .disconnected)
        #expect(model.snapshot.usage.activeJobs == 0)
        #expect(model.snapshot.error == "Blacksmith disconnected")
        #expect(!model.isRefreshing)
    }

    @Test(arguments: ["core-usage/current", "/api/user"])
    func replacementCredentialsInvalidateOldRefresh(pausedPath: String) async throws {
        let suite = "BlackBarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = ResponseGate(path: pausedPath, cookieFilter: "session=synthetic")
        AuthenticationProtocol.gate = gate
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuthenticationProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let model = AppModel(defaults: defaults, keychain: TestCookieStorage(), session: session,
                             websiteDataStore: .nonPersistent(), startServices: false)
        let oldRefresh = Task { await model.refresh() }
        for _ in 0..<100 where !gate.hasPaused { try await Task.sleep(for: .milliseconds(20)) }
        #expect(gate.hasPaused)
        try model.establishSession(cookieHeader: "session=replacement")
        await model.refresh()
        #expect(model.authState == .connected(login: "Replacement User"))
        #expect(model.snapshot.usage.activeJobs == 9)
        gate.release()
        await oldRefresh.value
        #expect(model.authState == .connected(login: "Replacement User"))
        #expect(model.snapshot.usage.activeJobs == 9)
    }

    @Test
    func blankOrganizationDoesNotOpenAWindow() {
        var message: String?
        let controller = BlacksmithLoginWindowController(owner: " ") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        controller.showWindow(nil)
        #expect(message == "Enter an organization before signing in to Blacksmith.")
        #expect(controller.window?.isVisible == false)
    }

    @Test
    func currentSessionCanStillRefresh() async throws {
        let suite = "BlackBarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        AuthenticationProtocol.gate = ResponseGate(path: "never-paused")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuthenticationProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let model = AppModel(defaults: defaults, keychain: TestCookieStorage(), session: session,
                             websiteDataStore: .nonPersistent(), startServices: false)
        await model.refresh()
        #expect(model.authState == .connected(login: "Synthetic User"))
        #expect(model.snapshot.usage.activeJobs == 4)
        #expect(model.snapshot.error == nil)
    }

    @Test
    func loginUsesAnIsolatedWebsiteSession() throws {
        let controller = BlacksmithLoginWindowController(owner: "synthetic-org") { _ in }
        let view = try #require(controller.window?.contentView as? WKWebView)
        #expect(!view.configuration.websiteDataStore.isPersistent)
        controller.close()
    }
}

private final class TestCookieStorage: CookieStorage {
    var value: String? = "session=synthetic"
    func set(_ value: String, account: String) { self.value = value }
    func get(account: String) -> String? { value }
    func delete(account: String) { value = nil }
}

private final class ResponseGate: @unchecked Sendable {
    private let lock = NSLock()
    private let path: String
    private let responseStatus: Int
    private let cookieFilter: String?
    private var paused = false
    private var released = false
    private var waiter: CheckedContinuation<Void, Never>?
    init(path: String, responseStatus: Int = 200, cookieFilter: String? = nil) {
        self.path = path
        self.responseStatus = responseStatus
        self.cookieFilter = cookieFilter
    }
    func status(for requestedPath: String) -> Int { requestedPath.hasSuffix(path) ? responseStatus : 200 }
    var hasPaused: Bool { lock.withLock { paused } }
    func pauseIfNeeded(_ request: URLRequest) async {
        guard request.url?.path.hasSuffix(path) == true,
              cookieFilter == nil || request.value(forHTTPHeaderField: "Cookie") == cookieFilter else { return }
        await withCheckedContinuation { continuation in
            lock.withLock {
                paused = true
                if released { continuation.resume() } else { waiter = continuation }
            }
        }
    }
    func release() {
        let pending = lock.withLock {
            released = true
            let pending = waiter
            waiter = nil
            return pending
        }
        pending?.resume()
    }
}

private final class AuthenticationProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var gate = ResponseGate(path: "")
    private var responseTask: Task<Void, Never>?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let gate = Self.gate
        responseTask = Task {
            guard let url = request.url else { return }
            await gate.pauseIfNeeded(request)
            guard !Task.isCancelled else { return }
            let json: String
            if url.path.hasSuffix("core-usage/current") {
                json = #"{"current_usage":{"amd64":{"vcpus":4,"jobs":4},"arm64":{"vcpus":0,"jobs":0},"macos":{"vcpus":0,"jobs":0}}}"#
            } else if url.path.hasSuffix("/api/user") {
                json = #"{"id":1,"name":"Synthetic User","email":"synthetic@example.test"}"#
            } else if url.path.hasSuffix("/jobs/runs") {
                json = "[]"
            } else if url.host == "status.blacksmith.sh" {
                json = #"{"page":{"status":"UP"},"activeIncidents":[],"activeMaintenances":[]}"#
            } else if url.path.hasSuffix("timeseries") {
                json = #"{"timeseries":[]}"#
            } else {
                json = #"{"buckets":[]}"#
            }
            let response = HTTPURLResponse(url: url, statusCode: gate.status(for: url.path), httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let body = request.value(forHTTPHeaderField: "Cookie") == "session=replacement"
                ? json.replacingOccurrences(of: "Synthetic User", with: "Replacement User")
                    .replacingOccurrences(of: "\"jobs\":4", with: "\"jobs\":9")
                : json
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { responseTask?.cancel() }
}
