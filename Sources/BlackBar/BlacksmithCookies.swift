import Foundation
import WebKit

enum BlacksmithCookies {
    static func matches(domain: String) -> Bool {
        let normalized = domain.lowercased()
        return normalized == "blacksmith.sh" || normalized.hasSuffix(".blacksmith.sh")
    }

    @MainActor
    static func cookies(in store: WKWebsiteDataStore) async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            store.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
    }

    @MainActor
    static func remove(from store: WKWebsiteDataStore) async {
        for cookie in await cookies(in: store) where matches(domain: cookie.domain) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.httpCookieStore.delete(cookie) { continuation.resume() }
            }
        }
    }
}
