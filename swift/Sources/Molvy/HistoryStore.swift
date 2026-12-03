import MolvyCore
import Foundation

/// Dictation history lives in its own private file (mode 0600, folder 0700) instead of
/// the preferences plist, so it stays out of `defaults read` and can be expired.
///
/// Only the agent writes it while it runs; the control panel asks the agent to delete
/// entries (`HISTORY_DELETE_NOTIFICATION`) and writes the file itself only when no agent
/// is running.
enum TranscriptHistoryFile {
    static let fileName = "History.json"

    static func load(from url: URL) -> [TranscriptHistoryEntry]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([TranscriptHistoryEntry].self, from: data)
    }

    static func save(_ entries: [TranscriptHistoryEntry], to url: URL) throws {
        let fm = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if entries.isEmpty {
            try? fm.removeItem(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        let data = try encoder.encode(entries)
        let temporary = directory.appendingPathComponent(".\(fileName).\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temporary.path, contents: data,
                            attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if rename(temporary.path, url.path) != 0 {
            let error = currentPOSIXError()
            try? fm.removeItem(at: temporary)
            throw error
        }
    }

    /// Entries older than `days` are dropped; 0 keeps everything. Entries saved before
    /// Molvy recorded a date are kept.
    static func applyingRetention(_ entries: [TranscriptHistoryEntry], days: Int,
                                  now: Date = Date()) -> [TranscriptHistoryEntry] {
        guard days > 0 else { return entries }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return entries.filter { ($0.createdAt ?? now) >= cutoff }
    }
}

/// How long dictation history is kept.
enum TranscriptHistoryRetention: Int, CaseIterable {
    case forever = 0
    case day = 1
    case week = 7
    case month = 30

    func title(language: InterfaceLanguage) -> String {
        switch self {
        case .forever: return localizedText("Всегда", "Forever", language: language)
        case .day: return localizedText("1 день", "1 day", language: language)
        case .week: return localizedText("7 дней", "7 days", language: language)
        case .month: return localizedText("30 дней", "30 days", language: language)
        }
    }
}

/// Posted by the control panel with `object` = the entry's UUID string; the agent deletes it.
let HISTORY_DELETE_NOTIFICATION = Notification.Name("app.molvy.mac.history-delete")
/// Posted by the agent after it changed the history file.
let HISTORY_CHANGED_NOTIFICATION = Notification.Name("app.molvy.mac.history-changed")
/// Posted by the agent when its status file changed (ready, recording, download progress…).
let AGENT_STATE_CHANGED_NOTIFICATION = Notification.Name("app.molvy.mac.agent-state-changed")
