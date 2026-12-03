import MolvyCore
import AppKit

/// First-run guide on the Home page: service → permissions → model → a test dictation
/// into a field inside this window. Shown until the user finishes or skips it; people
/// who already dictated before this guide existed never see it.
extension MolvyControlPanelApp {
    var shouldShowOnboarding: Bool {
        guard !settings.onboardingCompleted else { return false }
        if !settings.recentTranscriptEntries.isEmpty || !settings.dailyDictationUsage.isEmpty {
            settings.onboardingCompleted = true
            return false
        }
        return true
    }

    func onboardingViews() -> [NSView] {
        if onboardingStartedAt == nil { onboardingStartedAt = Date() }
        let running = MolvyAgentService.isAgentRunning()
        let state = AgentRuntimeStateStore.read()
        let missing = Permission.allCases.filter { !Permissions.isGranted($0) }
        let serviceDone = running && state?.status != "error"
        let permissionsDone = missing.isEmpty
        let modelDone = state?.speechModelReady == true
        let trialDone = onboardingTrialSucceeded()

        let title = uiLabel(t("Добро пожаловать в Molvy", "Welcome to Molvy"), size: 26, weight: .semibold)
        let subtitle = uiLabel(t("Четыре шага — и можно диктовать в любом приложении. Голос не покидает этот Mac.",
                                 "Four steps and you can dictate in any app. Your voice never leaves this Mac."),
                               size: 13, color: MolvyBrand.inkMuted)
        var views: [NSView] = [title, subtitle]

        // 1. Service
        var serviceAccessories: [NSView] = []
        if !running && serviceOperation == nil {
            serviceAccessories.append(primaryButton(t("Включить", "Turn on"), action: #selector(startAgentClicked(_:))))
        }
        views.append(uiCard([onboardingStep(1, done: serviceDone,
                                            title: t("Служба Molvy", "Molvy service"),
                                            detail: serviceDone
                                                ? t("Работает в фоне и слушает горячую клавишу.", "Runs in the background and listens for the shortcut.")
                                                : (serviceOperation != nil ? t("Запускается…", "Starting…")
                                                                           : t("Нужна, чтобы горячая клавиша работала в любом приложении.",
                                                                               "Needed for the shortcut to work in any app.")),
                                            accessories: serviceAccessories)]))

        // 2. Permissions, one row each
        var permissionRows: [NSView] = [onboardingStep(2, done: permissionsDone,
                                                       title: t("Разрешения", "Permissions"),
                                                       detail: permissionsDone ? t("Все три выданы.", "All three are granted.")
                                                           : t("macOS спросит по одному. Если окно не появилось, нажмите ещё раз — откроются Системные настройки.",
                                                               "macOS asks for each one. If nothing appears, click again to open System Settings."),
                                                       accessories: [])]
        if !permissionsDone {
            for (index, permission) in Permission.allCases.enumerated() {
                let granted = Permissions.isGranted(permission)
                var accessories: [NSView] = []
                if !granted {
                    let button = panelButton(t("Выдать", "Grant"), action: #selector(grantPermissionClicked(_:)))
                    button.tag = index
                    accessories.append(button)
                }
                permissionRows.append(uiRow(symbol: granted ? "checkmark.circle.fill" : "circle",
                                            symbolColor: granted ? MolvyBrand.success : MolvyBrand.inkFaint,
                                            title: permissionTitle(permission), detail: permissionDetail(permission),
                                            accessories: accessories))
            }
        }
        views.append(uiCard(permissionRows))

        // 3. Model
        let profile = settings.speechModelProfile
        let modelDetail: String
        if modelDone {
            modelDetail = t("Модель загружена и проверена.", "The model is downloaded and verified.")
        } else if let fraction = state?.downloadProgressFraction, state?.modelDownloadPhase == "downloading" {
            modelDetail = t("Скачиваю: \(Int(fraction * 100))%", "Downloading: \(Int(fraction * 100))%")
        } else {
            modelDetail = t("Один раз скачивается \(profile.shortName) (\(profile.localizedDownloadSize(language: language))), дальше всё работает без интернета.",
                            "\(profile.shortName) is downloaded once (\(profile.localizedDownloadSize(language: language))); after that everything works offline.")
        }
        views.append(uiCard([onboardingStep(3, done: modelDone, title: t("Модель речи", "Speech model"),
                                            detail: modelDetail, accessories: [])]))

        // 4. Test dictation into a field in this window
        let hotkey = localizedHotkeyName(settings.configuredHotkey, language: language)
        let hold = settings.triggerMode == .hold
        let howTo = hold
            ? t("Щёлкните в поле, зажмите \(hotkey), скажите фразу и отпустите.",
                "Click the field, hold \(hotkey), say something, then release.")
            : t("Щёлкните в поле, нажмите \(hotkey), скажите фразу и нажмите ещё раз.",
                "Click the field, press \(hotkey), say something, then press it again.")
        let previous = onboardingTrialField?.stringValue ?? ""
        let field = NSTextField()
        field.placeholderString = t("Сюда вставится текст", "Your text will appear here")
        field.stringValue = previous
        field.font = .systemFont(ofSize: 14)
        field.controlSize = .large
        field.isEnabled = serviceDone && permissionsDone && modelDone
        onboardingTrialField = field
        let trialColumn = uiColumn(spacing: 10)
        trialColumn.addFullWidth(onboardingStep(4, done: trialDone, title: t("Пробная диктовка", "Test dictation"),
                                                detail: trialDone ? t("Получилось! Так работает в любом приложении.",
                                                                      "It works! The same goes for any app.") : howTo,
                                                accessories: []))
        trialColumn.addFullWidth(field)
        views.append(uiCard([trialColumn]))

        let finish = primaryButton(trialDone ? t("Готово", "Done") : t("Пропустить", "Skip"),
                                   action: #selector(finishOnboardingClicked(_:)))
        let footer = NSStackView(views: [NSView(), finish])
        footer.orientation = .horizontal
        views.append(footer)
        return views
    }

    func onboardingStep(_ number: Int, done: Bool, title: String, detail: String, accessories: [NSView]) -> NSView {
        uiRow(symbol: done ? "checkmark.circle.fill" : "\(number).circle",
              symbolColor: done ? MolvyBrand.success : MolvyBrand.accentText,
              title: title, detail: detail, accessories: accessories)
    }

    func onboardingTrialSucceeded() -> Bool {
        if let text = onboardingTrialField?.stringValue, !text.trimmingCharacters(in: .whitespaces).isEmpty {
            return true
        }
        guard let startedAt = onboardingStartedAt,
              let newest = settings.recentTranscriptEntries.first?.createdAt else { return false }
        return newest >= startedAt
    }

    @objc func finishOnboardingClicked(_ sender: Any?) {
        settings.onboardingCompleted = true
        onboardingTrialField = nil
        lastRenderFingerprint = ""
        refresh(force: true)
    }
}
