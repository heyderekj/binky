import XCTest
@testable import Binky
@testable import BinkyCoreShared

final class MoveLogTests: XCTestCase {

    private func move(_ from: String, _ to: String?, day: Int = 0, host: String? = nil) -> MoveLog.Move {
        MoveLog.Move(date: Date(timeIntervalSince1970: 1_700_000_000 + Double(day) * 86_400), from: from, to: to, host: host)
    }

    private func makeLog(limit: Int = MoveLog.maxMoves) -> MoveLog {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("binky-moves-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return MoveLog(fileURL: dir.appendingPathComponent("moves.jsonl"), limit: limit)
    }

    private func outcome(_ entries: [SortBatchEntry], day: Int = 0) -> SortBatchOutcome {
        SortBatchOutcome(id: UUID(), started: Date(timeIntervalSince1970: 1_700_000_000 + Double(day) * 86_400), elapsed: 1, entries: entries)
    }

    private func entry(_ from: String, _ to: String?, _ disposition: SortDisposition = .moved) -> SortBatchEntry {
        SortBatchEntry(id: UUID(), sourcePath: from, destinationPath: to, category: .documents, disposition: disposition, reason: "", matchedRuleName: nil)
    }

    // MARK: - Trails

    func testSortedThenFiledByHandIsOneFile() {
        let trails = MoveLog.trails(from: [
            move("/D/document (3).pdf", "/D/Review/document (3).pdf", host: "example.com"),
            move("/D/other.zip", "/D/Archives/other.zip"),
            move("/D/Review/document (3).pdf", "/D/Taxes/W-2.pdf", day: 1),
        ])
        XCTAssertEqual(trails.map(\.currentName), ["W-2.pdf", "other.zip"], "newest first")
        XCTAssertEqual(trails[0].originalName, "document (3).pdf")
        XCTAssertEqual(trails[0].host, "example.com")
        XCTAssertEqual(trails[0].paths.count, 3)
    }

    func testUndoneThenSortedAgainIsStillOneFile() {
        let undo = MoveLog.undo(of: (URL(fileURLWithPath: "/D/Documents/a.txt"), URL(fileURLWithPath: "/D/a.txt")))
        let trails = MoveLog.trails(from: [move("/D/a.txt", "/D/Documents/a.txt"), undo, move("/D/a.txt", "/D/Work/a.txt")])
        XCTAssertEqual(trails.map(\.lastPath), ["/D/Work/a.txt"])
    }

    func testAFolderReachedThroughALinkIsTheSameFolder() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("binky-link-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let real = base.appendingPathComponent("Drive", isDirectory: true).path
        let link = base.appendingPathComponent("Downloads", isDirectory: true).path
        try fm.createDirectory(atPath: real + "/Review", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: link, withDestinationPath: real)

        let trails = MoveLog.trails(from: [
            move("\(link)/a.pem", "\(link)/Review/a.pem"),
            move("\(real)/Review/a.pem", "\(link)/Documents/a.pem"),
            move("\(link)/b.txt", "\(link)/Gone/b.txt"),   // "Gone" was never made
            move("\(real)/Gone/b.txt", nil),
        ])
        XCTAssertEqual(trails.map(\.lastPath), ["\(link)/Gone/b.txt", "\(link)/Documents/a.pem"])
        XCTAssertTrue(trails[0].endedInTrash)
    }

    func testTrashEndsTheTrail() {
        let trails = MoveLog.trails(from: [move("/D/a.dmg", "/D/Apps/a.dmg"), move("/D/Apps/a.dmg", nil, day: 30)])
        XCTAssertEqual(trails.count, 1)
        XCTAssertTrue(trails[0].endedInTrash)
        XCTAssertEqual(trails[0].lastPath, "/D/Apps/a.dmg")
    }

    func testSearchFindsOldNamesNewNamesFoldersAndSites() {
        let trail = MoveLog.trails(from: [move("/D/IMG_2041.png", "/D/Receipts/Café lunch.png", host: "mail.example.com")])[0]
        for query in [["img_2041"], ["cafe"], ["lunch", "receipts"], ["example.com"], ["2041", "lunch"]] {
            XCTAssertTrue(trail.matches(query), "\(query)")
        }
        XCTAssertFalse(trail.matches(["lunch", "dinner"]))
        XCTAssertFalse(trail.matches(["png/"]))
    }

    // MARK: - The file

    func testRecordsMovesAndTrashedExtrasOnly() {
        let log = makeLog()
        log.record(outcome([
            entry("/D/a.txt", "/D/Documents/a.txt"),
            entry("/D/b.txt", nil, .skippedDuplicate),
            entry("/D/c.part", nil, .skippedTransient),
            entry("/D/Documents/d.txt", "/D/Documents/d.txt", .kept),
        ]))
        XCTAssertEqual(log.load().map(\.from), ["/D/a.txt", "/D/b.txt"])
        XCTAssertEqual(log.load().map(\.to), ["/D/Documents/a.txt", nil])
    }

    func testStartsFromHistoryOnceOldestFirst() {
        let log = makeLog()
        let earlier = [outcome([entry("/D/2", "/X/2")], day: 2), outcome([entry("/D/1", "/X/1")], day: 1)]
        log.record(outcome([entry("/D/3", "/X/3")], day: 3), earlier: earlier)
        log.record(outcome([entry("/D/4", "/X/4")], day: 4), earlier: earlier)
        XCTAssertEqual(log.load().map(\.from), ["/D/1", "/D/2", "/D/3", "/D/4"])
        log.clear()
        XCTAssertTrue(log.load().isEmpty)
    }

    func testKeepsTheNewestAndSkipsBrokenLines() throws {
        let log = makeLog(limit: 10)
        for i in 0..<30 { log.append([move("/Downloads/file-\(i).txt", "/Downloads/Documents/file-\(i).txt")]) }
        let moves = log.load()
        XCTAssertLessThanOrEqual(moves.count, 11)
        XCTAssertGreaterThanOrEqual(moves.count, 10)
        XCTAssertEqual(moves.last?.from, "/Downloads/file-29.txt")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("binky-moves-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not json\n{\"date\":1700000000,\"from\":\"/D/a\",\"to\":\"/X/a\"}\n".utf8).write(to: dir)
        XCTAssertEqual(MoveLog(fileURL: dir).load().map(\.from), ["/D/a"])
    }
}
