@testable import BlackBar
import Foundation
import Testing

@Suite("Delayed dashboard sign-out", .serialized)
@MainActor
struct DelayedDashboardSignOutTests {
    @Test
    func delayedProductionResponsesDoNotReconnectAfterSignOut() async throws {
        let defaults = UserDefaults(suiteName: "blackbar-signout-\(UUID().uuidString)")!
        let keychain = Keychain(service: "blackbar-signout-\(UUID().uuidString)")
        try keychain.set("session=proof", account: "blacksmith-cookie")
        let model = AppModel(defaults: defaults, keychain: keychain, loadsStoredAuth: false)
        model.owner = "openclaw"
        model.repoFilter = ""

        let gate = DashboardResponseGate()
        DelayedBlacksmithProtocol.gate = gate
        DelayedBlacksmithProtocol.enabled = true
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DelayedBlacksmithProtocol.self]
        model.dashboardSession = URLSession(configuration: configuration)
        defer { DelayedBlacksmithProtocol.enabled = false }

        let refresh = Task { await model.refresh() }
        let started = Date()
        while gate.pausedPaths.isEmpty, Date().timeIntervalSince(started) < 3 {
            try await Task.sleep(for: .milliseconds(50))
        }
        print("paused=\(gate.pausedPaths.sorted().joined(separator: ","))")
        if gate.pausedPaths.isEmpty {
            Issue.record("dashboard client made no request")
            gate.release()
            await refresh.value
            return
        }
        model.signOut()
        gate.release()
        await refresh.value

        print("auth=\(model.authState)")
        print("active_jobs=\(model.snapshot.usage.activeJobs)")
        print("error=\(model.snapshot.error ?? "")")
        print("served_jobs=4")
        #expect(model.authState == .disconnected)
        #expect(model.snapshot.usage.activeJobs == 0)
        #expect(model.snapshot.error == "Blacksmith disconnected")
        #expect(gate.pausedPaths.contains { $0.contains("/user") })
        #expect(gate.pausedPaths.contains { $0.contains("core-usage/current") })
    }
}

final class DashboardResponseGate: @unchecked Sendable {
    private let lock = NSLock()
    private var paused: [String] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var pausedWaiters: [CheckedContinuation<Void, Never>] = []
    private var isReleased = false

    var pausedPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }

    func waitUntilPaused() async -> [String] {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if !paused.isEmpty {
                lock.unlock()
                continuation.resume()
                return
            }
            pausedWaiters.append(continuation)
            lock.unlock()
        }
        try? await Task.sleep(for: .milliseconds(200))
        return pausedPaths
    }

    func pause(_ path: String) async {
        let shouldWait: Bool = {
            lock.lock()
            defer { lock.unlock() }
            paused.append(path)
            let ready = paused.contains { $0.contains("core-usage/current") }
                && paused.contains { $0.contains("/user") && !$0.contains("github") }
            if ready {
                let waiters = pausedWaiters
                pausedWaiters.removeAll()
                for waiter in waiters {
                    waiter.resume()
                }
            }
            return !isReleased
        }()
        guard shouldWait else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if isReleased {
                lock.unlock()
                continuation.resume()
                return
            }
            releaseWaiters.append(continuation)
            lock.unlock()
        }
    }

    func release() {
        lock.lock()
        isReleased = true
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        lock.unlock()
        for waiter in waiters {
            waiter.resume()
        }
    }
}

final class DelayedBlacksmithProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var enabled = false
    nonisolated(unsafe) static var gate = DashboardResponseGate()

    override class func canInit(with request: URLRequest) -> Bool {
        guard enabled, let host = request.url?.host else { return false }
        return host == "dashboardbackend.blacksmith.sh" || host == "status.blacksmith.sh"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    nonisolated override func startLoading() {
        let url = self.request.url
        let client = self.client
        nonisolated(unsafe) let proto = self
        Task.detached {
            print("request=\(url?.absoluteString ?? "")")
            if url?.host == "dashboardbackend.blacksmith.sh" {
                await Self.gate.pause(url?.path ?? "")
            }
            let response = HTTPURLResponse(
                url: url ?? URL(string: "https://dashboardbackend.blacksmith.sh/")!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(proto, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(proto, didLoad: Self.body(for: url))
            client?.urlProtocolDidFinishLoading(proto)
        }
    }

    override func stopLoading() {}

    private static func body(for url: URL?) -> Data {
        let path = url?.path ?? ""
        let json: String
        if path.contains("core-usage/current") {
            json = #"{"current_usage":{"amd64":{"vcpus":4,"jobs":4},"arm64":{"vcpus":0,"jobs":0},"macos":{"vcpus":0,"jobs":0}}}"#
        } else if path.contains("/jobs/runs") {
            json = #"[{"id":1,"name":"build","status":"in_progress","workflow_name":"ci","repository_name":"openclaw/openclaw","github_url":"https://example.test/run"}]"#
        } else if path.hasSuffix("/user") {
            json = #"{"name":"Ada","email":"ada@example.test"}"#
        } else if url?.host == "status.blacksmith.sh" {
            json = #"{"page":{"status":"UP"},"activeIncidents":[],"activeMaintenances":[]}"#
        } else if path.contains("timeseries") {
            json = #"{"timeseries":[]}"#
        } else {
            json = #"{"buckets":[]}"#
        }
        return Data(json.utf8)
    }
}
