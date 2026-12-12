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
        self.organization = owner
        self.completion = completion
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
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

    required init?(coder: NSCoder) {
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { await finishIfAuthenticated() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        complete(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        complete(.failure(error))
    }

    private func finishIfAuthenticated() async {
        guard let host = webView.url?.host, BlacksmithCookies.matches(domain: host) else { return }
        let cookies = await BlacksmithCookies.cookies(in: webView.configuration.websiteDataStore)
        let backendCookies = cookies.filter { BlacksmithCookies.matches(domain: $0.domain) }
        guard !backendCookies.isEmpty else { return }
        let header = backendCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        guard header.contains("blacksmith") || header.contains("session") || header.contains("XSRF") else { return }
        guard (try? await BlacksmithDashboardClient(cookieHeader: header).fetchUser()) != nil else { return }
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
        "Enter an organization before signing in to Blacksmith."
    }
}
