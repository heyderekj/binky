// UpdateSignature.swift — decides whether a downloaded Binky may replace this one.

import CryptoKit
import Foundation

enum UpdateSignature {

    /// The public half of Binky's update key. `release.sh` signs each zip with the private half, which
    /// never leaves the developer's Mac. Changing this strands installed copies: they'd refuse the
    /// next update. See `tools/update-key.swift`.
    static let publicKey = "FaUW/RYz2S5lcxCgYh0MfyeOP8b9p1qOiNMIl+RHbL0="

    /// `signature` is the text of the release's `.zip.sig`: a base64 Ed25519 signature of the zip.
    static func isValid(_ signature: Data, for download: Data, publicKey: String = publicKey) -> Bool {
        guard let rawKey = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: rawKey),
              let text = String(data: signature, encoding: .utf8),
              let rawSignature = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return false }
        return key.isValidSignature(rawSignature, for: download)
    }

    /// The app is Binky, at the version the release promised. Without this, an old release that was
    /// signed properly could be offered again under a newer number.
    static func isExpected(_ app: URL, version: String) -> Bool {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        return info["CFBundleIdentifier"] as? String == "com.binky.app"
            && info["CFBundleShortVersionString"] as? String == version
    }
}
