import Foundation

/// Decides which VoiceSwap preferences are copied into Molvy's domain.
public enum LegacyDefaults {
    /// Runtime-only keys that describe the old process, not user choices.
    public static let skippedKeys: Set<String> = [
        "active_run_marker",
        "last_update_check_at",
        "last_update_check_result",
        "last_update_check_source",
        "last_update_check_version",
    ]

    /// User keys from `legacy` that the new domain does not already have.
    public static func toMigrate(legacy: [String: Any],
                                 existingKeys: Set<String>) -> [String: Any] {
        legacy.filter { key, _ in
            !skippedKeys.contains(key) && !existingKeys.contains(key)
        }
    }
}
