import BinkyCoreShared
import Foundation

/// Spots recovery codes and private keys among downloads, so they wait in Review instead of getting filed.
///
/// The answer is only ever a ``SecretKind``. What the file says is never returned, logged or stored.
/// Everything flagged here is something Slinky can take in; the checks are stricter than Slinky's own.
public enum SecretSpotter {

    /// Slinky's limit for a key file. Real ones are a few KB.
    static let maxBytes = 256 * 1024

    private static let extensions: Set<String> = ["txt", "p8", "pem", "key", "json"]

    /// Cheap check on the name first; the file is read only when its type and size fit.
    public static func kind(of url: URL) -> SecretKind? {
        guard extensions.contains(url.pathExtension.lowercased()),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= maxBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return kind(filename: url.lastPathComponent, data: data)
    }

    static func kind(filename: String, data: Data) -> SecretKind? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        switch (filename as NSString).pathExtension.lowercased() {
        case "p8", "pem", "key":
            return text.contains("PRIVATE KEY-----") ? .privateKey : nil
        case "json":
            // A Google service account: "type" near the top, and the key itself.
            let isServiceAccount = text.prefix(200).contains("\"type\"")
                && text.contains("\"private_key\"")
                && text.contains("PRIVATE KEY-----")
            return isServiceAccount ? .privateKey : nil
        case "txt":
            return mentionsRecoveryCodes(filename) || mentionsRecoveryCodes(text)
                ? (codeCount(in: text) >= 4 ? .recoveryCodes : nil)
                : nil
        default:
            return nil
        }
    }

    /// "github-recovery-codes.txt", "Backup codes", "2FA codes".
    private static func mentionsRecoveryCodes(_ text: String) -> Bool {
        text.range(
            of: #"(recovery|backup|back-up|scratch|2fa|two-factor|emergency)[ _-]*(login|sign-in|verification|access)?[ _-]*codes?"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// Different code-shaped entries, counted by the shape that finds the most: "a1b2c-3d4e5", "1234 5678",
    /// or one code to a line. Every one needs a digit, so a note about recovery codes doesn't match.
    private static func codeCount(in text: String) -> Int {
        let shapes = [
            #"(?<![\w-])(?=[A-Za-z-]*[0-9])[A-Za-z0-9]{4,8}(?:-[A-Za-z0-9]{4,8}){1,3}(?![\w-])"#,
            #"(?<![\w-])\d{4} \d{4}(?![\w-])"#,
            #"(?m)^[ \t]*(?:\d{1,2}[.):][ \t]+|[-*•][ \t]+)?(?:\d{6}|(?=[A-Za-z]*[0-9])[A-Za-z0-9]{7,12})[ \t]*\r?$"#,
        ]
        return shapes.map { distinctMatches(of: $0, in: text) }.max() ?? 0
    }

    private static func distinctMatches(of pattern: String, in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return Set(matches.compactMap { Range($0.range, in: text).map { text[$0] } }).count
    }
}
