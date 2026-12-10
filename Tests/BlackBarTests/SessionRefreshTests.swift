@testable import BlackBar
import Foundation
import Testing

@Suite("Session refresh", .serialized)
@MainActor
struct SessionRefreshTests {
    @Test
    func refreshKeepsTheAccountConnectedWhenTheCookieRemains() async throws {
        let harness = try Self.makeHarness()
        defer { harness.cleanup() }
        try harness.storeCookie("session=blacksmith")
        harness.installFetches(activeJobs: 2, login: "Ada")

        await harness.model.refresh()

        #expect(harness.model.authState == .connected(login: "Ada"))
        #expect(harness.model.snapshot.usage.activeJobs == 2)
    }

    @Test
    func inFlightRefreshDropsResultsThatStartedBeforeSignOut() async throws {
        let harness = try Self.makeHarness()
        defer { harness.cleanup() }
        try harness.storeCookie("session=blacksmith")
        let usageGate = RefreshPause()
        harness.installFetches(activeJobs: 4, login: "Ada", usagePause: usageGate)

        let refreshTask = Task { await harness.model.refresh() }
        await usageGate.waitUntilEntered()
        harness.model.signOut()
        usageGate.resume()
        await refreshTask.value

        #expect(harness.model.authState == .disconnected)
        #expect(harness.model.snapshot.usage.activeJobs == 0)
        #expect(harness.model.snapshot.error == "Blacksmith disconnected")
    }

    @Test
    func inFlightUserRefreshDoesNotReconnectAfterSignOut() async throws {
        let harness = try Self.makeHarness()
        defer { harness.cleanup() }
        try harness.storeCookie("session=blacksmith")
        let userGate = RefreshPause()
        harness.installFetches(activeJobs: 3, login: "Ada", userPause: userGate)

        let refreshTask = Task { await harness.model.refresh() }
        await userGate.waitUntilEntered()
        harness.model.signOut()
        userGate.resume()
        await refreshTask.value

        #expect(harness.model.authState == .disconnected)
        #expect(harness.model.snapshot.usage.activeJobs == 0)
        #expect(harness.model.snapshot.error == "Blacksmith disconnected")
    }

    private static func makeHarness() throws -> Harness {
        let suite = "BlackBarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let keychain = Keychain(service: suite)
        let model = AppModel(defaults: defaults, keychain: keychain, loadsStoredAuth: false)
        return Harness(model: model, defaults: defaults, keychain: keychain, suite: suite)
    }
}

@MainActor
private struct Harness {
    let model: AppModel
    let defaults: UserDefaults
    let keychain: Keychain
    let suite: String

    func storeCookie(_ header: String) throws {
        try keychain.set(header, account: "blacksmith-cookie")
    }

    func installFetches(
        activeJobs: Int,
        login: String,
        usagePause: RefreshPause? = nil,
        userPause: RefreshPause? = nil
    ) {
        let jobs = activeJobs
        let name = login
        model.usageLoader = { _, _, _ in
            if let usagePause {
                await usagePause.suspend()
            }
            return BlacksmithUsage(activeVCPU: jobs, activeJobs: jobs, queuedJobs: 0, runs: [])
        }
        model.userLoader = { _ in
            if let userPause {
                await userPause.suspend()
            }
            return BlacksmithUser(id: 1, name: name, email: nil, username: name)
        }
        model.statusLoader = {
            BlacksmithStatus(pageStatus: "UP", incidents: [], maintenances: [])
        }
    }

    func cleanup() {
        try? keychain.delete(account: "blacksmith-cookie")
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor
private final class RefreshPause {
    private var entered = false
    private var released = false
    private var entry: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func waitUntilEntered() async {
        if entered {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if self.entered {
                continuation.resume()
            } else {
                self.entry = continuation
            }
        }
    }

    func suspend() async {
        entered = true
        let entry = self.entry
        self.entry = nil
        entry?.resume()
        if released {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if self.released {
                continuation.resume()
            } else {
                self.release = continuation
            }
        }
    }

    func resume() {
        released = true
        let release = self.release
        self.release = nil
        release?.resume()
    }
}
