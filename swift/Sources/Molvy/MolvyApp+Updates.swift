import MolvyCore
import AppKit
import AVFoundation
import AudioToolbox
import Foundation
import CoreGraphics
import CryptoKit
import Darwin
import ApplicationServices
import FluidAudio
import IOKit
import QuartzCore
import Security
import ServiceManagement
import UniformTypeIdentifiers

extension MolvyApp {
    // MARK: - About dialog

    @objc func showAboutClicked(_ sender: NSMenuItem) {
        showAppForModal()
        let alert = NSAlert()
        alert.messageText = "Molvy \(currentBundleVersion())"
        let mode = settings.triggerMode == .hold ? L("удерживать", "hold") : L("нажать и нажать ещё раз", "press to start, press to stop")
        alert.informativeText = L("""
            Диктовка для Mac на Apple Silicon. Голос распознаётся на этом Mac.

            Клавиша:  \(hotkey.hotkey.name) (\(mode))
            Модель:   \(settings.speechModelProfile.aboutModelText)

            Ни облачного распознавания, ни телеметрии. В сеть Molvy ходит, только
            чтобы скачать модель и проверить обновления (и для ИИ-правки, если вы её включили).

            Открытый код, основан на SuperDictate и Parakey (Richard Courtman).
            github.com/Vasya2004/Molvy · лицензия MIT
            """, """
            Dictation for Apple Silicon Macs. Your voice is recognized on this Mac.

            Hotkey:  \(hotkey.hotkey.name) (\(mode))
            Model:   \(settings.speechModelProfile.aboutModelText)

            No cloud transcription, no telemetry. Molvy goes online only to download
            the model and check for updates (and for AI cleanup, if you turned it on).

            Open source, based on SuperDictate and on Parakey by Richard Courtman.
            github.com/Vasya2004/Molvy · MIT licensed
            """)
        // Use our app icon instead of NSAlert's default exclamation
        // mark. .icns lives in Contents/Resources/Molvy.icns;
        // NSImage(named:) on Bundle.main resolves it by filename
        // sans extension.
        if let icon = NSImage(named: "Molvy") {
            alert.icon = icon
        }
        alert.addButton(withTitle: L("ОК", "OK"))
        alert.addButton(withTitle: L("Открыть на GitHub", "View on GitHub"))
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(GITHUB_REPOSITORY_PAGE)
        }
    }

    // MARK: - Update flow

    func startUpdateCheckLoop() {
        guard updateCheckLoopTask == nil else { return }
        updateCheckLoopTask = Task.detached { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(UPDATE_CHECK_FIRST_DELAY_SECONDS * 1_000_000_000))
            while !Task.isCancelled {
                await self?.tickUpdateCheck()
                try? await Task.sleep(nanoseconds: UInt64(UPDATE_CHECK_INTERVAL_SECONDS * 1_000_000_000))
            }
        }
    }

    /// Silent update check: failures are recorded in diagnostics but
    /// never alerted. `source` distinguishes the periodic timer tick
    /// from the user re-enabling the settings toggle.
    func tickUpdateCheck(source: UpdateCheckSource = .automatic) async {
        guard settings.checkForUpdates else { return }
        let outcome = await UpdateCheck.fetchLatest()
        await MainActor.run {
            self.recordUpdateCheck(release: try? outcome.get(), source: source)
            guard let release = try? outcome.get() else { return }
            self.handleFetchedRelease(release)
        }
    }

    func recordUpdateCheck(release: GitHubRelease?, source: UpdateCheckSource) {
        let skippedVersions = source == .manual ? [] : settings.skippedVersions
        let result = updateCheckResult(
            for: release,
            currentVersion: currentBundleVersion(),
            skippedVersions: skippedVersions
        )
        settings.lastUpdateCheckAt = Date()
        settings.lastUpdateCheckSource = source
        settings.lastUpdateCheckResult = result
        settings.lastUpdateCheckVersion = release?.version ?? ""

        let versionText = release.map { " v\($0.version)" } ?? ""
        log("update check \(source.rawValue): \(result.rawValue)\(versionText)")
    }

    func handleFetchedRelease(_ release: GitHubRelease) {
        let current = currentBundleVersion()
        guard isNewer(release.version, than: current) else { return }
        if settings.skippedVersions.contains(release.version) {
            log("update available (v\(release.version)) but user skipped — staying quiet")
            return
        }
        let now = Date()
        if shouldSuppressUpdateForReminder(version: release.version,
                                           reminderVersion: reminderPausedUpdateVersion,
                                           reminderUntil: reminderPausedUntil,
                                           now: now) {
            if let reminderPausedUntil {
                log("update available (v\(release.version)) but reminder is paused until \(ISO8601DateFormatter().string(from: reminderPausedUntil))")
            }
            return
        }
        // Same version → the pause expired and the update is re-shown.
        // Newer version → it supersedes the paused one, so the stale
        // pause must not linger in diagnostics alongside the new
        // pending update. (An ACTIVE pause for this exact version
        // already returned above.)
        if shouldClearUpdateReminderPause(fetchedVersion: release.version,
                                          pausedVersion: reminderPausedUpdateVersion) {
            clearUpdateReminderPause()
        }
        log("update available: \(current) → v\(release.version)")
        pendingUpdate = release
        rebuildMenu()
    }


    func buildUpdateItem(for release: GitHubRelease) -> NSMenuItem {
        let parent = NSMenuItem(title: L("Обновить до v\(release.version)", "Update to v\(release.version)"),
                                action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false

        let whatsNew = NSMenuItem(title: L("Что нового…", "What's new…"),
                                  action: #selector(whatsNewClicked(_:)),
                                  keyEquivalent: "")
        whatsNew.target = self
        sub.addItem(whatsNew)

        let updateNow = NSMenuItem(title: L("Обновить сейчас…", "Update now…"),
                                   action: #selector(updateNowClicked(_:)),
                                   keyEquivalent: "")
        updateNow.target = self
        sub.addItem(updateNow)

        let remindLater = NSMenuItem(title: L("Напомнить через сутки", "Remind me in 24 hours"),
                                     action: #selector(remindMeLaterClicked(_:)),
                                     keyEquivalent: "")
        remindLater.target = self
        sub.addItem(remindLater)

        let skip = NSMenuItem(title: L("Пропустить v\(release.version)", "Skip v\(release.version)"),
                              action: #selector(skipVersionClicked(_:)),
                              keyEquivalent: "")
        skip.target = self
        sub.addItem(skip)

        parent.submenu = sub
        return parent
    }

    func showReleaseNotes(for release: GitHubRelease) {
        showAppForModal()
        let alert = NSAlert()
        alert.messageText = "Molvy v\(release.version)"
        var body = release.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty { body = "(No release notes available for this version.)" }
        else if body.count > 1500 { body = String(body.prefix(1500)) + "\n\n…" }
        alert.informativeText = body
        alert.addButton(withTitle: L("Закрыть", "Close"))
        alert.addButton(withTitle: L("Открыть в браузере", "Open in Browser"))
        let response = alert.runModal()
        if response == .alertSecondButtonReturn,
           let url = URL(string: release.htmlURL) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func whatsNewClicked(_ sender: NSMenuItem) {
        guard let release = pendingUpdate else { return }
        showReleaseNotes(for: release)
    }

    @objc func updateNowClicked(_ sender: NSMenuItem) {
        guard let release = pendingUpdate else { return }
        startUpdate(for: release)
    }

    @objc func remindMeLaterClicked(_ sender: NSMenuItem) {
        guard let release = pendingUpdate else { return }
        pauseUpdateReminder(for: release)
    }

    @objc func skipVersionClicked(_ sender: NSMenuItem) {
        guard let release = pendingUpdate else { return }
        var skipped = settings.skippedVersions
        if !skipped.contains(release.version) {
            skipped.append(release.version)
            settings.skippedVersions = skipped
            log("user skipped v\(release.version); suppressing until a newer release")
        }
        pendingUpdate = nil
        clearUpdateReminderPause()
        rebuildMenu()
    }

    @objc func checkForUpdatesClicked(_ sender: NSMenuItem) {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        rebuildMenu()
        manualUpdateCheckTask = Task { [weak self] in
            let outcome = await UpdateCheck.fetchLatest()
            guard !Task.isCancelled,
                  let self,
                  !self.isTerminating else { return }
            self.manualUpdateCheckTask = nil
            self.recordUpdateCheck(release: try? outcome.get(), source: .manual)
            self.finishManualUpdateCheck(outcome)
        }
    }

    func finishManualUpdateCheck(_ outcome: Result<GitHubRelease, UpdateCheckFailure>) {
        manualUpdateCheckTask = nil
        isCheckingForUpdates = false
        let release: GitHubRelease
        switch outcome {
        case .failure(let failure):
            rebuildMenu()
            showUpdateCheckFailedAlert(failure)
            return
        case .success(let fetched):
            release = fetched
        }

        let current = currentBundleVersion()
        guard isNewer(release.version, than: current) else {
            if pendingUpdate?.version == release.version {
                pendingUpdate = nil
            }
            rebuildMenu()
            showUpToDateAlert(currentVersion: current)
            return
        }

        if settings.skippedVersions.contains(release.version) {
            settings.skippedVersions = settings.skippedVersions.filter { $0 != release.version }
        }
        clearUpdateReminderPause()
        pendingUpdate = release
        rebuildMenu()
        showUpdateAvailableAlert(for: release, currentVersion: current)
    }

    func showUpdateAvailableAlert(for release: GitHubRelease, currentVersion: String) {
        showAppForModal()
        let alert = NSAlert()
        alert.messageText = L("Доступна Molvy v\(release.version)", "Molvy v\(release.version) is available")
        alert.informativeText = L("У вас v\(currentVersion). Ничего не установится, пока вы не нажмёте «Обновить сейчас».", "You're running v\(currentVersion). Nothing is installed unless you choose Update Now.")
        alert.addButton(withTitle: L("Обновить сейчас", "Update Now"))
        alert.addButton(withTitle: L("Что нового", "What's New"))
        // Dismissing pauses reminders for 24 h (and hides the update
        // menu item), so the button must say so — "Later" implied a
        // consequence-free dismissal.
        alert.addButton(withTitle: L("Напомнить через сутки", "Remind Me in 24 Hours"))
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            startUpdate(for: release)
        } else if response == .alertSecondButtonReturn {
            showReleaseNotes(for: release)
        } else {
            pauseUpdateReminder(for: release)
        }
    }

    func pauseUpdateReminder(for release: GitHubRelease) {
        setUpdateReminderPause(version: release.version,
                               until: Date().addingTimeInterval(UPDATE_REMIND_LATER_SECONDS))
        pendingUpdate = nil
        if let reminderPausedUntil {
            log("user chose remind later for v\(release.version); paused until \(ISO8601DateFormatter().string(from: reminderPausedUntil))")
        }
        rebuildMenu()
    }

    // MARK: "Remind me later" pause state
    //
    // The in-memory fields drive menu/diagnostics decisions; the
    // Settings copies survive relaunches. The pause used to be
    // memory-only, so quitting inside the 24 h window re-prompted the
    // user ~30 s after the next launch. These two helpers are the ONLY
    // write paths so memory and defaults can never disagree.

    func setUpdateReminderPause(version: String, until: Date) {
        reminderPausedUpdateVersion = version
        reminderPausedUntil = until
        settings.updateReminderPausedVersion = version
        settings.updateReminderPausedUntil = until
    }

    func clearUpdateReminderPause() {
        reminderPausedUpdateVersion = nil
        reminderPausedUntil = nil
        settings.updateReminderPausedVersion = nil
        settings.updateReminderPausedUntil = nil
    }

    /// Restores a persisted pause at launch. Either half missing or
    /// corrupt (the validated Settings accessors degrade those to nil)
    /// means no pause: clear the leftover half rather than carrying
    /// incoherent state.
    func restoreUpdateReminderPause() {
        guard let version = settings.updateReminderPausedVersion,
              let until = settings.updateReminderPausedUntil else {
            clearUpdateReminderPause()
            return
        }
        reminderPausedUpdateVersion = version
        reminderPausedUntil = until
    }

    func showUpToDateAlert(currentVersion: String) {
        showAppForModal()
        let language = settings.interfaceLanguage
        let alert = NSAlert()
        alert.messageText = localizedText("Molvy актуален", "Molvy is up to date", language: language)
        alert.informativeText = localizedText("Установлена версия v\(currentVersion).",
                                              "You're running v\(currentVersion).", language: language)
        alert.addButton(withTitle: L("ОК", "OK"))
        alert.runModal()
    }

    func showUpdateCheckFailedAlert(_ failure: UpdateCheckFailure) {
        showAppForModal()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Не удалось проверить обновления", "Couldn't check for updates")
        alert.informativeText = manualUpdateCheckFailureText(failure)
        alert.addButton(withTitle: L("ОК", "OK"))
        alert.runModal()
    }

    func startUpdate(for release: GitHubRelease) {
        showManualUpdateRequired(
            for: release,
            reason: localizedText("Чтобы обновить Molvy, запустите установщик ещё раз.",
                                  "Molvy updates by running the installer again.",
                                  language: settings.interfaceLanguage)
        )
    }

    func showManualUpdateRequired(for release: GitHubRelease, reason: String) {
        log("update click: manual update required: \(reason)")
        showAppForModal()
        let language = settings.interfaceLanguage
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = localizedText("Нужно обновить вручную", "Manual update needed", language: language)
        alert.informativeText = """
        \(reason)

        \(localizedText("Выполните эту команду в Терминале:", "To update, run this command in Terminal:", language: language))

        \(MOLVY_INSTALL_COMMAND)
        """
        alert.addButton(withTitle: localizedText("Открыть страницу релиза", "Open Release Page", language: language))
        alert.addButton(withTitle: localizedText("Закрыть", "Close", language: language))
        let response = alert.runModal()
        if response == .alertFirstButtonReturn,
           let url = URL(string: release.htmlURL) {
            NSWorkspace.shared.open(url)
        }
    }

    func launchUpdateProgressApp(statePath: String,
                                         logPath: String,
                                         targetVersion: String) throws -> String {
        let sourceAppURL = Bundle.main.bundleURL
        guard sourceAppURL.pathExtension == "app",
              let executableName = Bundle.main.executableURL?.lastPathComponent else {
            throw posixError(EINVAL)
        }

        let progressAppURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(UPDATE_PROGRESS_APP_PREFIX)\(UUID().uuidString).app",
                                    isDirectory: true)
        try FileManager.default.copyItem(at: sourceAppURL, to: progressAppURL)

        let executableURL = progressAppURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent(executableName)

        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = [
            UPDATE_PROGRESS_ARGUMENT,
            statePath,
            logPath,
            targetVersion,
            progressAppURL.path,
        ]
        proc.environment = systemToolProcessEnvironment()

        do {
            try proc.run()
            return progressAppURL.path
        } catch {
            try? FileManager.default.removeItem(at: progressAppURL)
            throw error
        }
    }
}
