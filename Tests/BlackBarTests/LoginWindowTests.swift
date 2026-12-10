@testable import BlackBar
import Foundation
import ObjectiveC
import Testing
import WebKit

@Suite("Login window", .serialized)
@MainActor
struct LoginWindowTests {
    @Test("the login window requests one encoded redirect")
    func requestsEncodedRedirect() throws {
        let spy = LoginLoadSpy()
        spy.install()
        defer { spy.restore() }

        for owner in ["openclaw", "acme&org"] {
            let controller = BlacksmithLoginWindowController(owner: owner) { _ in }
            controller.showWindow(nil)
            controller.close()
        }

        #expect(spy.urls.count == 2)
        for url in spy.urls {
            print("login=\(url.absoluteString)")
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            #expect(components.host == "dashboardbackend.blacksmith.sh")
            #expect(components.path == "/login/github")
            #expect(components.fragment == nil)
            let redirect = components.queryItems?.filter { $0.name == "redirect" }
            #expect(redirect?.count == 1)
        }
        #expect(spy.urls[0].absoluteString.contains("openclaw"))
        #expect(spy.urls[1].absoluteString.contains("acme%26org"))
        #expect(spy.urls[1].absoluteString.contains("acme&org") == false)
    }

    @Test("a blank organization does not leave the login window open")
    func blankOrganizationClosesWithoutARequest() {
        let spy = LoginLoadSpy()
        spy.install()
        defer { spy.restore() }

        var message = ""
        let controller = BlacksmithLoginWindowController(owner: " ") { result in
            if case let .failure(error) = result {
                message = error.localizedDescription
            }
        }
        controller.showWindow(nil)

        print("blank=\(message)")
        print("visible=\(controller.window?.isVisible == true)")
        print("requests=\(spy.urls.count)")
        #expect(message == "Enter an organization before signing in to Blacksmith.")
        #expect(controller.window?.isVisible != true)
        #expect(spy.urls.isEmpty)
    }
}

private final class LoginLoadSpy: NSObject {
    private(set) var urls: [URL] = []
    private var original: IMP?

    func install() {
        let selector = #selector(WKWebView.load(_:))
        guard let method = class_getInstanceMethod(WKWebView.self, selector) else { return }
        original = method_getImplementation(method)
        let spy = self
        let block: @convention(block) (WKWebView, URLRequest) -> WKNavigation? = { _, request in
            if let url = request.url {
                spy.urls.append(url)
            }
            return nil
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    func restore() {
        let selector = #selector(WKWebView.load(_:))
        guard let method = class_getInstanceMethod(WKWebView.self, selector), let original else { return }
        method_setImplementation(method, original)
    }
}
