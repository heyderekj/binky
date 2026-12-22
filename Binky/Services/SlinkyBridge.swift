import AppKit
import Foundation

/// Detects Slinky (`com.slinky.app`) and opens recovery codes or a key file in it, only when the person asks.
enum SlinkyBridge {
    static let bundleID = "com.slinky.app"

    static let marketingURL = URL(string: "https://slinkyfiles.com")!

    static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    /// One file at a time: Slinky imports one export per open. It asks to be unlocked first if it's locked.
    static func open(_ url: URL, completion: @escaping (Bool) -> Void) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            completion(false)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration) { _, error in
            DispatchQueue.main.async { completion(error == nil) }
        }
    }
}
