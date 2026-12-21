import Foundation
import Security
import Sparkle

@MainActor
final class SparkleController: NSObject {
    static let shared = SparkleController()

    private final class ImmediateInstallHandler: @unchecked Sendable {
        private let handler: () -> Void

        init(_ handler: @escaping () -> Void) {
            self.handler = handler
        }

        func install() {
            self.handler()
        }
    }

    static let defaultsKey = "autoUpdateEnabled"
    private var controller: SPUStandardUpdaterController?
    private var immediateInstallHandler: ImmediateInstallHandler?

    override private init() {
        super.init()
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app", Self.isDeveloperIDSigned(bundleURL: bundleURL) else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        self.controller = controller
        self.setAutomaticUpdates(UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? true)
        controller.startUpdater()
    }

    var canCheckForUpdates: Bool { self.controller != nil }
    var isUpdateReady: Bool { self.immediateInstallHandler != nil }

    func setAutomaticUpdates(_ enabled: Bool) {
        self.controller?.updater.automaticallyChecksForUpdates = enabled
        self.controller?.updater.automaticallyDownloadsUpdates = enabled
    }

    func checkForUpdates() {
        self.controller?.checkForUpdates(nil)
    }

    func installUpdate() {
        guard let immediateInstallHandler else {
            self.checkForUpdates()
            return
        }
        immediateInstallHandler.install()
    }

    private static func isDeveloperIDSigned(bundleURL: URL) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundleURL as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
              let code = staticCode else { return false }

        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certs.first else { return false }

        if let summary = SecCertificateCopySubjectSummary(leaf) as String? {
            return summary.hasPrefix("Developer ID Application:")
        }
        return false
    }
}

extension SparkleController: SPUUpdaterDelegate {
    private nonisolated func clearPendingInstall() {
        Task { @MainActor in self.immediateInstallHandler = nil }
    }

    nonisolated func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        self.clearPendingInstall()
    }

    nonisolated func userDidCancelDownload(_ updater: SPUUpdater) {
        self.clearPendingInstall()
    }

    nonisolated func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        let handler = ImmediateInstallHandler(immediateInstallHandler)
        Task { @MainActor in self.immediateInstallHandler = handler }
        return true
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        self.clearPendingInstall()
    }

    nonisolated func updater(
        _ updater: SPUUpdater,
        userDidMake choice: SPUUserUpdateChoice,
        forUpdate item: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        if choice != .dismiss { self.clearPendingInstall() }
    }
}
