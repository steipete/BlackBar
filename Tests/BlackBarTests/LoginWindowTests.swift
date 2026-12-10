@testable import BlackBar
import Foundation
import Testing
import WebKit

@Suite("Login window", .serialized)
@MainActor
struct LoginWindowTests {
    @Test("the login window loads one encoded redirect")
    func loadsEncodedRedirect() async throws {
        for owner in ["openclaw", "acme&org"] {
            let controller = BlacksmithLoginWindowController(owner: owner) { _ in }
            controller.showWindow(nil)
            let webView = try #require(controller.window?.contentView as? WKWebView)
            let deadline = Date().addingTimeInterval(3)
            while webView.url == nil, Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            let url = try #require(webView.url)
            print("login=\(url.absoluteString)")
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            #expect(components.host == "dashboardbackend.blacksmith.sh")
            #expect(components.path == "/login/github")
            #expect(components.fragment == nil)
            #expect(components.queryItems?.filter { $0.name == "redirect" }.count == 1)
            controller.close()
        }
    }

    @Test("a blank organization does not leave the login window open")
    func blankOrganizationClosesWithoutARequest() async throws {
        var message = ""
        let controller = BlacksmithLoginWindowController(owner: " ") { result in
            if case let .failure(error) = result {
                message = error.localizedDescription
            }
        }
        controller.showWindow(nil)
        print("blank=\(message)")
        print("visible=\(controller.window?.isVisible == true)")
        #expect(message == "Enter an organization before signing in to Blacksmith.")
        #expect(controller.window?.isVisible != true)
    }
}
