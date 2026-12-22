import Foundation

/// What a held-back file looks like. The kind is all Binky keeps; never what's inside.
public enum SecretKind: String, Codable, Sendable {
    case recoveryCodes
    case privateKey

    /// The "why" line in Review, the preview and the sort summary.
    public var looksLikeLine: String {
        switch self {
        case .recoveryCodes:
            return String(localized: "Looks like recovery codes.", comment: "Why a file waits in Review: 2FA recovery codes.")
        case .privateKey:
            return String(localized: "Looks like a private key.", comment: "Why a file waits in Review: private key file.")
        }
    }
}
