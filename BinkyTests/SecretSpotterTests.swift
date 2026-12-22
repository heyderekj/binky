import XCTest
@testable import Binky
@testable import BinkyCoreShared
@testable import BinkyCoreSort

/// Every code and key here is made up.
final class SecretSpotterTests: XCTestCase {

    private let hyphenated = "a1b2c-3d4e5\nf6a7b-8c9d0\ne1f2a-3b4c5\nd6e7f-8a9b0\n"
    private let pem = "-----BEGIN PRIVATE KEY-----\nEXAMPLE\n-----END PRIVATE KEY-----\n"

    private func kind(_ name: String, _ text: String) -> SecretKind? {
        SecretSpotter.kind(filename: name, data: Data(text.utf8))
    }

    func testRecoveryCodesByFileName() {
        XCTAssertEqual(kind("github-recovery-codes.txt", hyphenated), .recoveryCodes)
        XCTAssertEqual(kind("github-recovery-codes (1).txt", hyphenated), .recoveryCodes)
        XCTAssertEqual(kind("npm_recovery_codes.txt", hyphenated), .recoveryCodes)
        XCTAssertEqual(kind("Backup-codes-example.txt", "1. 1234 5678\n2. 8765 4321\n3. 1122 3344\n4. 5566 7788\n"), .recoveryCodes)
        XCTAssertEqual(kind("2FA codes.txt", "123456\n654321\n112233\n445566\n"), .recoveryCodes)
        XCTAssertEqual(kind("discord_backup_codes.txt", "a1b2c3d4\r\ne5f6a7b8\r\n11aa22bb\r\n33cc44dd\r\n"), .recoveryCodes)
    }

    func testRecoveryCodesByWhatTheFileSays() {
        XCTAssertEqual(kind("codes.txt", "SAVE YOUR BACKUP CODES\nKeep them somewhere safe.\n\n" + hyphenated), .recoveryCodes)
    }

    func testOrdinaryTextIsLeftAlone() {
        XCTAssertNil(kind("list.txt", hyphenated), "code-shaped, but nothing says recovery codes")
        XCTAssertNil(kind("recovery-codes.txt", "a1b2c-3d4e5\nf6a7b-8c9d0\n"), "two is a guess")
        XCTAssertNil(kind("recovery-codes.txt", "a1b2c-3d4e5\na1b2c-3d4e5\na1b2c-3d4e5\na1b2c-3d4e5\n"), "one code, four times")
        XCTAssertNil(kind("notes.txt", "Print the backup codes.\nA long-term plan, well-known names, self-made tools and open-source code.\nplease\nrestore\naccounts\ntomorrow\n"))
        XCTAssertNil(kind("orders.txt", "Your access codes shipped.\nOrder 123456 shipped\nOrder 654321 shipped\nOrder 112233 shipped\nOrder 445566 shipped\n"))
    }

    func testPrivateKeysButNotPublicOnes() {
        XCTAssertEqual(kind("AuthKey_EXAMPLE123.p8", pem), .privateKey)
        XCTAssertEqual(kind("server.pem", pem.replacingOccurrences(of: "PRIVATE", with: "RSA PRIVATE")), .privateKey)
        XCTAssertEqual(
            kind("project-example.json", #"{"type": "service_account", "private_key": "-----BEGIN PRIVATE KEY-----\nEXAMPLE"}"#),
            .privateKey
        )
        XCTAssertNil(kind("chain.pem", "-----BEGIN CERTIFICATE-----\nEXAMPLE\n-----END CERTIFICATE-----\n"))
        XCTAssertNil(kind("id.pem", "-----BEGIN PUBLIC KEY-----\nEXAMPLE\n-----END PUBLIC KEY-----\n"))
        XCTAssertNil(kind("package.json", #"{"type": "module", "name": "example"}"#))
        XCTAssertNil(SecretSpotter.kind(filename: "Deck.key", data: Data([0x50, 0x4B, 0x03, 0x04, 0xFF, 0xFE])), "a Keynote file")
    }

    func testOnlySmallFilesOfTheRightTypeAreRead() throws {
        let dir = try makeFolder()
        let big = dir.appendingPathComponent("recovery-codes.txt")
        try Data((hyphenated + String(repeating: "x", count: SecretSpotter.maxBytes)).utf8).write(to: big)
        XCTAssertNil(SecretSpotter.kind(of: big))
        let page = dir.appendingPathComponent("recovery-codes.html")
        try Data(hyphenated.utf8).write(to: page)
        XCTAssertNil(SecretSpotter.kind(of: page))
        XCTAssertNil(SecretSpotter.kind(of: dir.appendingPathComponent("missing.txt")))
    }

    // MARK: - In a sort

    func testSortHoldsCodesInReviewAndThePreviewAgrees() async throws {
        let root = try makeFolder()
        let codes = try write(hyphenated, to: "github-recovery-codes.txt", in: root)
        let notes = try write("Buy milk.", to: "notes.txt", in: root)
        let snapshot = makeSnapshot(root: root)

        let preview = await SortPreviewPlanner.preview(files: [codes, notes], snapshot: snapshot)
        XCTAssertEqual(preview.map(\.category), [.review, .documents])
        XCTAssertEqual(preview.first?.whyLine, SecretKind.recoveryCodes.looksLikeLine)

        let rows = await sort([codes, notes], snapshot)
        let held = try XCTUnwrap(rows.first { $0.sourcePath == codes.path })
        XCTAssertEqual(held.category, .review)
        XCTAssertEqual(held.secretKind, .recoveryCodes)
        XCTAssertEqual(held.destinationPath, root.appendingPathComponent("Review/github-recovery-codes.txt").path)
        XCTAssertEqual(held.userFacingWhyDescription(), SecretKind.recoveryCodes.looksLikeLine)
        let filed = try XCTUnwrap(rows.first { $0.sourcePath == notes.path })
        XCTAssertEqual(filed.category, .documents)
        XCTAssertNil(filed.secretKind)

        // What gets saved to history says what kind it is, never what it says.
        let saved = String(decoding: try JSONEncoder().encode(rows), as: UTF8.self)
        XCTAssertFalse(saved.contains("a1b2c"))
    }

    func testTurnedOffItFilesAsBefore() async throws {
        let root = try makeFolder()
        let codes = try write(hyphenated, to: "github-recovery-codes.txt", in: root)
        let rows = await sort([codes], makeSnapshot(root: root, holdSecrets: false))
        XCTAssertEqual(rows.first?.category, .documents)
        XCTAssertNil(rows.first?.secretKind)
    }

    func testYourOwnRuleWins() async throws {
        let root = try makeFolder()
        let codes = try write(hyphenated, to: "github-recovery-codes.txt", in: root)
        var rule = SortRule.fresh(order: 1)
        rule.name = "Text"
        rule.matchExtensions = ["txt"]
        rule.destinationRelativePath = "Text"
        let rows = await sort([codes], makeSnapshot(root: root, rules: [rule]))
        XCTAssertEqual(rows.first?.destinationPath, root.appendingPathComponent("Text/github-recovery-codes.txt").path)
        XCTAssertNil(rows.first?.secretKind)
    }

    func testHistoryFromOlderVersionsStillOpens() throws {
        let entry = SortBatchEntry(id: UUID(), sourcePath: "/a", destinationPath: "/b", category: .review, disposition: .moved, reason: "", matchedRuleName: nil, secretKind: .privateKey)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        XCTAssertEqual(try decode(json).secretKind, .privateKey)
        json["secretKind"] = "somethingFromTheFuture"
        XCTAssertNil(try decode(json).secretKind)
        json["secretKind"] = nil
        XCTAssertNil(try decode(json).secretKind)
    }

    // MARK: - Helpers

    private func decode(_ json: [String: Any]) throws -> SortBatchEntry {
        try JSONDecoder().decode(SortBatchEntry.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func makeFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("binky-spotter-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func write(_ text: String, to name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name).standardizedFileURL
        try Data(text.utf8).write(to: url)
        return url
    }

    private func sort(_ urls: [URL], _ snapshot: SortPreferencesSnapshot) async -> [SortBatchEntry] {
        await SortWork.runSortWorkLoop(
            workURLs: urls, snapshot: snapshot, rootOverride: [:], gate: SortRunGate(), progress: nil, hooks: .detached
        ).rows
    }

    private func makeSnapshot(root: URL, holdSecrets: Bool = true, rules: [SortRule] = []) -> SortPreferencesSnapshot {
        SortPreferencesSnapshot(
            excludeExtensions: [],
            excludeNameFragments: [],
            sortCustomRulesEnabled: !rules.isEmpty,
            sortRoutingRules: rules,
            sortAppendNewSemanticTagEnabled: false,
            assignFinderTagsOnSortEnabled: false,
            finderTagDefaultsByCategory: [:],
            globalInboxRoot: root,
            watchRegistry: WatchPipelineRegistry(globalPath: root.path, routinePaths: []),
            presetsByID: [:],
            sortDuplicateMode: .off,
            sortSmartScreenshotNamesEnabled: false,
            sortDetectReceiptsEnabled: false,
            watchRecursiveOneLevel: false,
            savedPresetOrder: [],
            globalSkipTagSet: [],
            slowMode: false,
            sortMoveLooseFoldersEnabled: false,
            sortLooseFoldersDestinationRelative: "",
            sortHoldSecretsEnabled: holdSecrets
        )
    }
}
