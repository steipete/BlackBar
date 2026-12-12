import Foundation
import Testing
import WebKit
@testable import BlackBar

@Suite("Blacksmith session cookies")
struct BlacksmithCookieTests {
    @Test
    func domainsRespectTheBlacksmithBoundary() {
        for domain in ["blacksmith.sh", ".blacksmith.sh", "app.blacksmith.sh", "DASHBOARDBACKEND.BLACKSMITH.SH"] {
            #expect(BlacksmithCookies.matches(domain: domain))
        }
        for domain in ["example.test", "notblacksmith.sh", "blacksmith.sh.example.test"] {
            #expect(!BlacksmithCookies.matches(domain: domain))
        }
    }

    @Test @MainActor
    func removesOnlyBlacksmithCookies() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        for domain in ["app.blacksmith.sh", "example.test", "notblacksmith.sh"] {
            let cookie = try #require(HTTPCookie(properties: [
                .domain: domain, .path: "/", .name: "synthetic", .value: "test"
            ]))
            await store.httpCookieStore.setCookie(cookie)
        }
        #expect(await BlacksmithCookies.cookies(in: store).count == 3)
        await BlacksmithCookies.remove(from: store)
        let domains = Set(await BlacksmithCookies.cookies(in: store).map(\.domain))
        #expect(domains == ["example.test", "notblacksmith.sh"])
    }
}
