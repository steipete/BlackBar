import AppKit
import Foundation
import WebKit

@MainActor
final class BlacksmithLoginWindowController: NSWindowController, WKNavigationDelegate {
    typealias Completion = (Result<String, Error>) -> Void

    private let webView: WKWebView
    private let organization: String
    private let completion: Completion
    private var completed = false

    init(owner: String, completion: @escaping Completion) {
        organization = owner
        self.completion = completion
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Login to Blacksmith"
        window.center()
        window.contentView = webView
        super.init(window: window)
        webView.navigationDelegate = self
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        guard let loginURL = DashboardURL.githubLogin(organization: organization) else {
            complete(.failure(BlacksmithLoginError.missingOrganization))
            return
        }
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
        NSApp.activate(ignoringOtherApps: true)
        webView.load(URLRequest(url: loginURL))
    }

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        Task { await finishIfAuthenticated() }
    }

    func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) {
        complete(.failure(error))
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
        complete(.failure(error))
    }

    private func finishIfAuthenticated() async {
        guard let host = webView.url?.host, host.contains("blacksmith.sh") else { return }
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let backendCookies = cookies.filter { $0.domain.contains("blacksmith.sh") || $0.domain.contains("dashboardbackend.blacksmith.sh") }
        guard !backendCookies.isEmpty else { return }
        let header = backendCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        guard header.contains("blacksmith") || header.contains("session") || header.contains("XSRF"), (try? await BlacksmithDashboardClient(cookieHeader: header).fetchUser()) != nil else { return }
        complete(.success(header))
    }

    private func complete(_ result: Result<String, Error>) {
        guard !completed else { return }
        completed = true
        completion(result)
        close()
    }
}

enum BlacksmithLoginError: LocalizedError {
    case missingOrganization

    var errorDescription: String? {
        switch self {
        case .missingOrganization:
            "Enter an organization before signing in to Blacksmith."
        }
    }
}

private extension WKHTTPCookieStore {
    func allCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }
}
