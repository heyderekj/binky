import SwiftUI
import AppKit

struct HistorySheet: View {
    @EnvironmentObject var prefs: BinkyPreferences
    @Environment(\.dismiss) private var dismiss
    /// When set, rows with stored batch summary data show “Open Summary…”.
    var onOpenSessionSummary: ((SessionRecord) -> Void)?

    @State private var weeklyDigestPresentation: WeeklyDigestShareModel?
    @State private var query = ""
    /// Every file Binky moved, newest first. Loaded once when the sheet opens.
    @State private var trails: [MoveLog.Trail] = []
    @State private var found: [FoundFile] = []

    private var words: [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            header
            if !trails.isEmpty {
                searchField
            }
            Divider()
            if !words.isEmpty {
                searchResults
            } else if prefs.sessionHistory.isEmpty {
                emptyState
            } else {
                historyList
            }
        }
        .frame(minWidth: 420, minHeight: 300)
        .background(.ultraThinMaterial)
        .sheet(item: $weeklyDigestPresentation) { model in
            WeeklyDigestActionsSheet(model: model)
        }
        .task {
            let earlier = prefs.sessionHistory
            trails = await Task.detached {
                MoveLog.shared.seedIfNeeded(from: earlier.compactMap(\.sortOutcome))
                return MoveLog.trails(from: MoveLog.shared.load())
            }.value
        }
        .task(id: words) {
            guard !words.isEmpty else { found = []; return }
            try? await Task.sleep(for: .milliseconds(120))   // let typing settle
            guard !Task.isCancelled else { return }
            let terms = words
            let all = trails
            let matches = await Task.detached { FoundFile.search(terms, in: all) }.value
            guard !Task.isCancelled else { return }
            found = matches
        }
    }

    // MARK: - Where did it go?

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(String(localized: "Where did it go?", comment: "History: search field for files Binky moved."), text: $query)
                .textFieldStyle(.plain)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .accessibilityLabel(String(localized: "Clear search", comment: "VoiceOver: empties the History search field."))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .card(cornerRadius: 8)
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var searchResults: some View {
        if found.isEmpty {
            VStack(spacing: 6) {
                Text(String(localized: "No sign of it.", comment: "History search: nothing found."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(String(localized: "Binky only knows the files it moved.", comment: "History search: nothing found, explanation."))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(found) { file in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if file.name != file.trail.originalName {
                            Text(String(localized: "Arrived as “\(file.trail.originalName)”.", comment: "History search: the file's name before Binky renamed it."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Text(file.whereLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(dateLine(for: file.trail))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                    if let url = file.url {
                        Button(String(localized: "Show in Finder", comment: "History search: reveal the file.")) {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
                .listRowSeparatorTint(.primary.opacity(0.08))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func dateLine(for trail: MoveLog.Trail) -> String {
        let date = dateFormatter.string(from: trail.date)
        guard let host = trail.host, !host.isEmpty else { return date }
        return String(localized: "\(date) · from \(host)", comment: "History search: when the file moved, and the site it came from.")
    }

    private var header: some View {
        HStack {
            Text(String(localized: "History", comment: "History window title."))
                .font(.headline)
            Spacer()
            if WeeklyDigestShareModel.build(from: prefs.sessionHistory) != nil {
                Button(String(localized: "This week’s digest card…", comment: "History sheet: weekly digest opener.")) {
                    weeklyDigestPresentation = WeeklyDigestShareModel.build(from: prefs.sessionHistory)
                }
                .font(.caption)
                .foregroundStyle(binkyTintColor)
                .buttonStyle(.plain)
            }
            if !prefs.sessionHistory.isEmpty || !trails.isEmpty {
                Button(String(localized: "Clear", comment: "Clear session history list.")) {
                    prefs.clearHistory()
                    trails = []
                    query = ""
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            Button(String(localized: "Done", comment: "Dismiss sheet.")) { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "clock")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
            Text(String(localized: "No sessions yet.", comment: "History empty state."))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var historyList: some View {
        List(prefs.sessionHistory) { record in
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(dateFormatter.string(from: record.timestamp))
                            .font(.caption.weight(.medium))
                        if let routineNameChip = routineName(for: record) {
                            HStack(spacing: 3) {
                                Image(systemName: "repeat.circle")
                                    .font(.system(size: 8, weight: .semibold))
                                Text(routineNameChip)
                                    .font(.system(size: 9, weight: .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(binkyTintColor.opacity(0.12))
                            )
                            .foregroundStyle(binkyTintColor)
                            .accessibilityLabel(String(localized: "Routine: \(routineNameChip)", comment: "VoiceOver: history row chip naming the routine."))
                        }
                    }
                    Text(record.formats.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    if let statsLine = Self.sessionVoiceStatsLine(for: record), !statsLine.isEmpty {
                        Text(statsLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let originLine = Self.originHostsSummary(for: record), !originLine.isEmpty {
                        Text(originLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    if let onOpenSessionSummary, record.batchSummaryData != nil {
                        Button(String(localized: "Open Summary…", comment: "History row: reopen stored batch completion dialog.")) {
                            onOpenSessionSummary(record)
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(binkyTintColor)
                        .help(String(localized: "Show the move/review summary from this run.", comment: "History Open Summary tooltip."))
                    }
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 3) {
                    Text(historySessionFileCountLabel(record.fileCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if isSortSessionRecord(record), record.totalBytesMoved > 0 {
                        Text(formattedSize(record.totalBytesMoved) + String(localized: " moved", comment: "Suffix after size in history row."))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.vertical, 4)
            .listRowSeparatorTint(.primary.opacity(0.08))
            .contextMenu {
                let urls = sessionCompressibleURLs(record)
                if DinkyBridge.isInstalled, !urls.isEmpty {
                    Button(String(localized: "Send session files to Dinky", comment: "History context menu.")) {
                        _ = DinkyBridge.openFiles(urls)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func routineName(for record: SessionRecord) -> String? {
        guard let data = record.batchSummaryData,
              let outcome = try? JSONDecoder().decode(SortBatchOutcome.self, from: data) else { return nil }
        return outcome.matchedRoutine(in: prefs.savedPresets)?.name
    }

    private func sessionCompressibleURLs(_ record: SessionRecord) -> [URL] {
        guard let data = record.batchSummaryData,
              let outcome = try? JSONDecoder().decode(SortBatchOutcome.self, from: data) else { return [] }
        let moved = outcome.entries.compactMap { e -> URL? in
            guard e.disposition == .moved, let d = e.destinationPath else { return nil }
            return URL(fileURLWithPath: d)
        }
        return DinkyBridge.compressibleURLs(from: moved)
    }

    private func isSortSessionRecord(_ record: SessionRecord) -> Bool {
        guard let data = record.batchSummaryData else { return false }
        return (try? JSONDecoder().decode(SortBatchOutcome.self, from: data)) != nil
    }

    private func historySessionFileCountLabel(_ count: Int) -> String {
        String.localizedStringWithFormat(
            NSLocalizedString("history_session_file_count", bundle: .main, comment: "History row; plural by file count."),
            count
        )
    }

    private func formattedSize(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024) }
        return String(format: "%.1f MB", mb)
    }

    private static func sessionVoiceStatsLine(for record: SessionRecord) -> String? {
        guard let data = record.batchSummaryData,
              let outcome = try? JSONDecoder().decode(SortBatchOutcome.self, from: data) else { return nil }
        return outcome.voiceSessionStatsLine
    }

    /// Comma-separated download sources from stored sort batch, when present.
    private static func originHostsSummary(for record: SessionRecord) -> String? {
        guard let data = record.batchSummaryData,
              let outcome = try? JSONDecoder().decode(SortBatchOutcome.self, from: data) else { return nil }
        let hosts = outcome.entries
            .compactMap(\.originHost)
            .filter { !$0.isEmpty }
        guard !hosts.isEmpty else { return nil }
        let unique = Array(Set(hosts)).sorted()
        let preview = unique.prefix(4)
        let suffix = unique.count > 4 ? "…" : ""
        return String(localized: "From: ", comment: "History row: where-from prefix.")
            + preview.joined(separator: ", ")
            + suffix
    }
}

/// A search result: where the file is now, checked on disk.
private struct FoundFile: Identifiable, Sendable {
    let trail: MoveLog.Trail
    /// Where it is now. nil when it's in the Trash or no longer where Binky left it.
    let url: URL?

    var id: Int { trail.id }
    var name: String { url?.lastPathComponent ?? trail.currentName }

    init(_ trail: MoveLog.Trail) {
        self.trail = trail
        // Where Binky left it, or back where it started if someone put it back.
        url = trail.endedInTrash ? nil : [trail.lastPath, trail.paths[0]]
            .first { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    static func search(_ words: [String], in trails: [MoveLog.Trail]) -> [FoundFile] {
        trails.lazy.filter { $0.matches(words) }.prefix(200).map(FoundFile.init)
    }

    var whereLine: String {
        if trail.endedInTrash {
            return String(localized: "Went to the Trash.", comment: "History search: where the file is.")
        }
        guard let url else {
            return String(localized: "Last seen in \(Self.folder(of: trail.lastPath)).", comment: "History search: the file is no longer where Binky left it; folder path.")
        }
        if url.path == trail.paths[0] {
            return String(localized: "Back in \(Self.folder(of: url.path)).", comment: "History search: the file is where it started, e.g. after an undo; folder path.")
        }
        return String(localized: "In \(Self.folder(of: url.path)).", comment: "History search: where the file is; folder path.")
    }

    private static func folder(of path: String) -> String {
        ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
    }
}
