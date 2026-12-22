import Foundation

/// Where files went, for "Where did it go?" in History. Names, folders and dates only.
///
/// Session history keeps the last 50 sorts so they can be undone. This remembers single moves for much
/// longer, one JSON line each, in Application Support.
public struct MoveLog: Sendable {

    public struct Move: Codable, Equatable, Sendable {
        public let date: Date
        public let from: String
        /// nil when the file went to the Trash.
        public let to: String?
        /// Site it was downloaded from, when known.
        public let host: String?

        public init(date: Date, from: String, to: String?, host: String? = nil) {
            self.date = date
            self.from = from
            self.to = to
            self.host = host
        }
    }

    /// One file, followed through every move: sorted into Review, then filed by hand, is one trail.
    public struct Trail: Identifiable, Equatable, Sendable {
        public let id: Int
        /// The name it arrived with.
        public let originalName: String
        /// Oldest first, starting with where it came from.
        public let paths: [String]
        public let endedInTrash: Bool
        public let date: Date
        public let host: String?

        public var lastPath: String { paths[paths.count - 1] }
        public var currentName: String { (lastPath as NSString).lastPathComponent }

        /// Every word has to turn up in one of its names, its folder, or the site it came from.
        public func matches(_ words: [String]) -> Bool {
            let folder = ((lastPath as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let places = Set(paths.map { ($0 as NSString).lastPathComponent }).union([folder, host ?? ""])
            return words.allSatisfy { word in
                places.contains { $0.localizedStandardContains(word) }
            }
        }
    }

    public static let shared = MoveLog(fileURL: defaultFileURL())
    public static let maxMoves = 5000

    private static let lock = NSLock()
    private let fileURL: URL
    private let limit: Int

    public init(fileURL: URL, limit: Int = MoveLog.maxMoves) {
        self.fileURL = fileURL
        self.limit = limit
    }

    private static func defaultFileURL() -> URL {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return support
            .appendingPathComponent("Binky", isDirectory: true)
            .appendingPathComponent("moves.jsonl", isDirectory: false)
    }

    // MARK: Writing

    /// Adds what a finished sort moved. `earlier` fills a brand-new log from the history already kept.
    public func record(_ outcome: SortBatchOutcome, earlier: @autoclosure () -> [SortBatchOutcome] = []) {
        seedIfNeeded(from: earlier())
        append(Self.moves(in: outcome))
    }

    /// The first time, start from the sorts History still has. Does nothing once the log exists.
    public func seedIfNeeded(from outcomes: @autoclosure () -> [SortBatchOutcome]) {
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }
        append(outcomes().sorted { $0.started < $1.started }.flatMap(Self.moves(in:)))
    }

    public func append(_ moves: [Move]) {
        guard !moves.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var lines = Data()
        for move in moves {
            guard let line = try? encoder.encode(move) else { continue }
            lines.append(line)
            lines.append(0x0A)
        }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: lines)
        } else {
            try? lines.write(to: fileURL, options: .atomic)
        }
        trimIfNeeded()
    }

    public func clear() {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Lets it run a little over before rewriting, so most sorts only add a few lines.
    private func trimIfNeeded() {
        // Not URL resource values: those are cached on `fileURL`, so the size would never grow.
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size > limit * 40, let data = try? Data(contentsOf: fileURL) else { return }   // no line is shorter
        let lines = data.split(separator: 0x0A)
        guard lines.count > limit + limit / 10 else { return }
        var kept = Data(lines.suffix(limit).joined(separator: [0x0A]))
        kept.append(0x0A)
        try? kept.write(to: fileURL, options: .atomic)
    }

    // MARK: Reading

    /// Oldest first. A line that can't be read is skipped.
    public func load() -> [Move] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(Move.self, from: Data($0)) }
    }

    /// Joins moves that follow on from each other. Newest first.
    public static func trails(from moves: [Move]) -> [Trail] {
        var finished: [Trail] = []
        var byPath: [String: Trail] = [:]
        var folders = ResolvedFolders()
        for (index, move) in moves.enumerated() {
            let earlier = byPath.removeValue(forKey: folders.key(for: move.from))
            let trail = Trail(
                id: index,
                originalName: earlier?.originalName ?? (move.from as NSString).lastPathComponent,
                paths: (earlier?.paths ?? [move.from]) + (move.to.map { [$0] } ?? []),
                endedInTrash: move.to == nil,
                date: move.date,
                host: earlier?.host ?? move.host
            )
            if let to = move.to {
                // Something newer in the same spot means the older file is gone from there.
                if let replaced = byPath.updateValue(trail, forKey: folders.key(for: to)), replaced.paths.first != trail.paths.first {
                    finished.append(replaced)
                }
            } else {
                finished.append(trail)
            }
        }
        return (finished + byPath.values).sorted { $0.id > $1.id }
    }

    /// One spelling per file. A folder reached through a link (Downloads kept on another drive) can be
    /// logged by its short path in one move and its real path in the next.
    private struct ResolvedFolders {
        private var known: [String: String] = [:]

        mutating func key(for path: String) -> String {
            let path = path as NSString
            return (resolved(path.deletingLastPathComponent) as NSString).appendingPathComponent(path.lastPathComponent)
        }

        /// A folder that's gone is resolved from the closest parent that's still there.
        private mutating func resolved(_ folder: String) -> String {
            if let known = known[folder] { return known }
            let parent = (folder as NSString).deletingLastPathComponent
            let result: String
            if parent == folder || FileManager.default.fileExists(atPath: folder) {
                result = (folder as NSString).resolvingSymlinksInPath
            } else {
                result = (resolved(parent) as NSString).appendingPathComponent((folder as NSString).lastPathComponent)
            }
            known[folder] = result
            return result
        }
    }

    /// An undo is one more move, back to where the file came from.
    public static func undo(of pair: (destination: URL, source: URL)) -> Move {
        Move(date: Date(), from: pair.destination.path, to: pair.source.path)
    }

    static func moves(in outcome: SortBatchOutcome) -> [Move] {
        outcome.entries.compactMap { entry in
            switch entry.disposition {
            case .moved:
                return Move(date: outcome.started, from: entry.sourcePath, to: entry.destinationPath, host: entry.originHost)
            case .skippedDuplicate:   // only recorded when the extra copy went to the Trash
                return Move(date: outcome.started, from: entry.sourcePath, to: nil, host: entry.originHost)
            default:
                return nil
            }
        }
    }
}
