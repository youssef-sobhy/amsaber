import Sparkle
import SwiftUI

/// Sparkle updates: checks the appcast on the site once a day and offers new versions.
/// Only runs from a built .app (swift run and tests have no bundle to update).
@MainActor
final class Updates: ObservableObject {
    static let shared = Updates()
    let controller: SPUStandardUpdaterController?
    @Published var canCheck = false

    private init() {
        let bundled = Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        controller = bundled ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil) : nil
        controller?.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    func check() { controller?.checkForUpdates(nil) }

    var automatic: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue; objectWillChange.send() }
    }

    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
}
