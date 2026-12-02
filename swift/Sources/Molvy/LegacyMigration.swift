import Foundation
import MolvyCore

// One-time migration from the app's previous identity (VoiceSwap,
// bundle id `com.vasya2004.voiceswap`) to Molvy (`app.molvy.mac`).
// macOS keys preferences, Application Support folders and the login
// agent by name, so without this step a renamed build would start with
// empty settings while the old agent kept listening for the hotkey.
//
// The legacy data is copied, never deleted: the old preferences plist and
// support folder stay where they are so a rollback to VoiceSwap still works.

let LEGACY_VOICESWAP_DEFAULTS_DOMAIN = "com.vasya2004.voiceswap"
let LEGACY_VOICESWAP_AGENT_LABEL = "com.vasya2004.voiceswap.agent"
let LEGACY_VOICESWAP_SUPPORT_DIR_NAME = "VoiceSwap"
let LEGACY_MIGRATION_MARKER_KEY = "migrated_from_voiceswap"

enum LegacyVoiceSwapMigration {
    static func runIfNeeded(defaults: UserDefaults = .standard,
                            fileManager: FileManager = .default,
                            homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard !defaults.bool(forKey: LEGACY_MIGRATION_MARKER_KEY) else { return }

        if let legacy = defaults.persistentDomain(forName: LEGACY_VOICESWAP_DEFAULTS_DOMAIN) {
            let current = defaults.persistentDomain(forName: SETTINGS_SUITE) ?? [:]
            let values = LegacyDefaults.toMigrate(legacy: legacy, existingKeys: Set(current.keys))
            for (key, value) in values {
                defaults.set(value, forKey: key)
            }
            log("migration: copied \(values.count) VoiceSwap preference(s)")
        }

        migratePendingDictations(fileManager: fileManager, homeDirectory: homeDirectory)
        retireLegacyAgent(fileManager: fileManager, homeDirectory: homeDirectory)

        defaults.set(true, forKey: LEGACY_MIGRATION_MARKER_KEY)
    }

    /// Recovery audio that VoiceSwap had not transcribed yet.
    private static func migratePendingDictations(fileManager: FileManager, homeDirectory: URL) {
        let support = homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
        let source = support
            .appendingPathComponent(LEGACY_VOICESWAP_SUPPORT_DIR_NAME, isDirectory: true)
            .appendingPathComponent("PendingDictations", isDirectory: true)
        let destination = support
            .appendingPathComponent(APP_SUPPORT_DIR_NAME, isDirectory: true)
            .appendingPathComponent("PendingDictations", isDirectory: true)
        guard let items = try? fileManager.contentsOfDirectory(at: source,
                                                               includingPropertiesForKeys: nil),
              !items.isEmpty else { return }
        do {
            try fileManager.createDirectory(at: destination,
                                            withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
        } catch {
            log("migration: cannot create \(destination.path): \(error.localizedDescription)")
            return
        }
        var copied = 0
        for item in items {
            let target = destination.appendingPathComponent(item.lastPathComponent)
            guard !fileManager.fileExists(atPath: target.path) else { continue }
            do {
                try fileManager.copyItem(at: item, to: target)
                copied += 1
            } catch {
                log("migration: cannot copy \(item.lastPathComponent): \(error.localizedDescription)")
            }
        }
        log("migration: copied \(copied) pending dictation item(s)")
    }

    /// Stops the VoiceSwap login agent so two apps never fight over the hotkey.
    private static func retireLegacyAgent(fileManager: FileManager, homeDirectory: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(getuid())/\(LEGACY_VOICESWAP_AGENT_LABEL)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            log("migration: launchctl bootout failed: \(error.localizedDescription)")
        }

        let plist = homeDirectory
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(LEGACY_VOICESWAP_AGENT_LABEL).plist")
        if fileManager.fileExists(atPath: plist.path) {
            do {
                try fileManager.removeItem(at: plist)
                log("migration: removed legacy login agent")
            } catch {
                log("migration: cannot remove legacy login agent: \(error.localizedDescription)")
            }
        }
    }
}
