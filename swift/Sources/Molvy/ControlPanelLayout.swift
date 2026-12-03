import MolvyCore
import AppKit
import AVFoundation

/// The Molvy window: a sidebar of everyday sections and a settings sheet over it.
/// Layout follows the design system (https://claude.ai/artifact/Rkpd1HR6CxudbG81kwMbLm).
extension MolvyControlPanelApp {

    // MARK: - Root

    func makeContentView() -> NSView {
        let root = MolvySurfaceView(fill: MolvyBrand.surface0)
        let sidebar = makeSidebar()
        let content = makeHubContent()
        root.addSubview(sidebar)
        root.addSubview(content)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 214),
            content.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.topAnchor.constraint(equalTo: root.topAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        if let pane = settingsPane {
            let overlay = makeSettingsOverlay(pane)
            root.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                overlay.topAnchor.constraint(equalTo: root.topAnchor),
                overlay.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            ])
        }
        return root
    }

    func hubFingerprint() -> String {
        let entries = visibleHistoryEntries
        let todayKey = dictationUsageDayKey(for: Date(), calendar: .current)
        let today = settings.dailyDictationUsage.first { $0.day == todayKey }
        return [String(hubSection.rawValue),
                String(settingsPane?.rawValue ?? -1),
                String(entries.count),
                entries.map(\.id.uuidString).joined().hashValue.description,
                String(settings.transcriptCorrections.count),
                settings.onboardingCompleted ? "o1" : "o0",
                String(today?.characterCount ?? 0),
                todayKey,
                settings.dictationLanguage.rawValue,
                settings.checkForUpdates ? "u1" : "u0",
                String(settings.triggerMode.rawValue)].joined(separator: ",")
    }

    /// Multi-line labels report their height for `preferredMaxLayoutWidth`; in the narrow
    /// settings sheet that must not exceed the real column, or the text gets clipped.
    func limitWrappingLabels(in view: NSView, to width: CGFloat) {
        for subview in view.subviews {
            if let label = subview as? NSTextField, !label.isEditable, label.maximumNumberOfLines != 1 {
                label.preferredMaxLayoutWidth = label.preferredMaxLayoutWidth > 0
                    ? min(label.preferredMaxLayoutWidth, width) : width
                label.setContentCompressionResistancePriority(.required, for: .vertical)
                label.maximumNumberOfLines = 0
                label.lineBreakMode = .byWordWrapping
            }
            limitWrappingLabels(in: subview, to: width)
        }
    }

    func restoreScrollOffset(_ scroll: NSScrollView?, to offset: CGFloat) {
        guard offset > 0, let scroll, let document = scroll.documentView else { return }
        let maximum = max(0, document.bounds.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(offset, maximum)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: - Sidebar

    func makeSidebar() -> NSView {
        let sidebar = MolvySurfaceView(fill: MolvyBrand.sidebar)
        let rule = MolvySurfaceView(fill: MolvyBrand.hairline)
        sidebar.addSubview(rule)

        let brand = NSStackView(views: [MolvyMarkView(height: 16),
                                        uiLabel("Molvy", size: 18, weight: .semibold)])
        brand.orientation = .horizontal
        brand.alignment = .centerY
        brand.spacing = 9

        let nav = NSStackView()
        nav.orientation = .vertical
        nav.alignment = .leading
        nav.spacing = 2
        let items: [(ControlPanelHubSection, String, String, String)] = [
            (.home, "house", "Главная", "Home"),
            (.history, "clock.arrow.circlepath", "История", "History"),
            (.dictionary, "character.book.closed", "Словарь", "Dictionary"),
            (.stats, "chart.bar", "Статистика", "Statistics"),
        ]
        for (section, symbol, ru, en) in items {
            let item = navItem(title: t(ru, en), symbol: symbol, selected: hubSection == section && settingsPane == nil,
                               action: #selector(selectHubSectionClicked(_:)), tag: section.rawValue)
            nav.addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: nav.widthAnchor).isActive = true
        }

        let bottom = NSStackView()
        bottom.orientation = .vertical
        bottom.alignment = .leading
        bottom.spacing = 8
        let missing = Permission.allCases.filter { !Permissions.isGranted($0) }
        if !missing.isEmpty {
            let warning = sidebarWarning(missingCount: missing.count)
            bottom.addArrangedSubview(warning)
            warning.widthAnchor.constraint(equalTo: bottom.widthAnchor).isActive = true
        }
        let settingsItem = navItem(title: t("Настройки", "Settings"), symbol: "gearshape",
                                   selected: settingsPane != nil,
                                   action: #selector(openSettingsPaneClicked(_:)),
                                   tag: ControlPanelSettingsPane.general.rawValue)
        bottom.addArrangedSubview(settingsItem)
        settingsItem.widthAnchor.constraint(equalTo: bottom.widthAnchor).isActive = true
        bottom.addArrangedSubview(padded(serviceStatusLine(), horizontal: 10, vertical: 2))

        for view in [brand, nav, bottom] {
            view.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(view)
        }
        NSLayoutConstraint.activate([
            rule.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            rule.topAnchor.constraint(equalTo: sidebar.topAnchor),
            rule.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            rule.widthAnchor.constraint(equalToConstant: 1),
            brand.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 22),
            brand.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 46),
            nav.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
            nav.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            nav.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 22),
            bottom.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
            bottom.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            bottom.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -14),
        ])
        return sidebar
    }

    func sidebarWarning(missingCount: Int) -> NSView {
        let card = MolvySurfaceView(fill: MolvyBrand.warningTint, radius: 10)
        let title = uiLabel(t("Нужно разрешений: \(missingCount)", "Permissions needed: \(missingCount)"),
                            size: 12, weight: .semibold, color: MolvyBrand.warning)
        let detail = uiLabel(t("Без них диктовка не работает", "Dictation needs them to work"),
                             size: 11, color: MolvyBrand.inkMuted)
        detail.preferredMaxLayoutWidth = 160
        let text = NSStackView(views: [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        text.translatesAutoresizingMaskIntoConstraints = false
        pin(text, inside: card, horizontal: 12, vertical: 9)
        let hit = NSButton(title: "", target: self, action: #selector(openSettingsPaneClicked(_:)))
        hit.tag = ControlPanelSettingsPane.permissions.rawValue
        hit.isBordered = false
        hit.setAccessibilityLabel(t("Открыть разрешения", "Open permissions"))
        hit.translatesAutoresizingMaskIntoConstraints = false
        pin(hit, inside: card, horizontal: 0, vertical: 0)
        return card
    }

    func serviceStatusLine() -> NSView {
        let running = MolvyAgentService.isAgentRunning()
        let status = AgentRuntimeStateStore.read()?.status ?? ""
        let healthy = running && ["ready", "recording", "transcribing"].contains(status)
        let text: String
        let color: NSColor
        if serviceOperation != nil || (running && status == "starting") {
            text = t("Запускается…", "Starting…"); color = MolvyBrand.warning
        } else if healthy {
            text = t("Работает", "Running"); color = MolvyBrand.success
        } else if running {
            text = displayStatus(status); color = MolvyBrand.warning
        } else {
            text = t("Выключен", "Off"); color = MolvyBrand.inkFaint
        }
        let dot = MolvySurfaceView(fill: color, radius: 3.5)
        dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        let row = NSStackView(views: [dot,
                                      uiLabel(text, size: 11.5, weight: .medium, color: MolvyBrand.inkMuted),
                                      uiLabel("· v\(currentBundleVersion())", size: 11.5, color: MolvyBrand.inkFaint)])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        return row
    }

    // MARK: - Hub content

    func makeHubContent() -> NSView {
        let column = uiColumn(spacing: 24, insets: NSEdgeInsets(top: 44, left: 36, bottom: 32, right: 36))
        switch hubSection {
        case .home: (shouldShowOnboarding ? onboardingViews() : homeViews()).forEach { column.addFullWidth($0) }
        case .history: historyViews().forEach { column.addFullWidth($0) }
        case .dictionary: dictionaryViews().forEach { column.addFullWidth($0) }
        case .stats: statsViews().forEach { column.addFullWidth($0) }
        }
        let scroll = scrollContainer(for: column)
        hubScrollView = scroll
        return scroll
    }

    func homeViews() -> [NSView] {
        var views: [NSView] = []
        let running = MolvyAgentService.isAgentRunning()
        let state = AgentRuntimeStateStore.read()
        let healthy = serviceOperation == nil && running
            && ["ready", "recording", "transcribing"].contains(state?.status ?? "")

        if healthy {
            let hotkey = localizedHotkeyName(settings.configuredHotkey, language: language)
            let hold = settings.triggerMode == .hold
            let headline = NSStackView(views: [
                uiLabel(hold ? t("Зажмите", "Hold") : t("Нажмите", "Press"), size: 26, weight: .semibold),
                keyCap(hotkey, size: 15),
                uiLabel(t("и говорите", "and speak"), size: 26, weight: .semibold),
            ])
            headline.orientation = .horizontal
            headline.alignment = .centerY
            headline.spacing = 10
            let subtitle = uiLabel(hold
                ? t("Отпустите — текст появится там, где стоит курсор. В любом приложении.",
                    "Release it and the text appears at the cursor, in any app.")
                : t("Нажмите ещё раз — текст появится там, где стоит курсор. В любом приложении.",
                    "Press again and the text appears at the cursor, in any app."),
                size: 13, color: MolvyBrand.inkMuted)
            let hero = uiColumn(spacing: 6)
            hero.addFullWidth(headline)
            hero.addFullWidth(subtitle)
            views.append(hero)
        } else if !running && serviceOperation == nil {
            let start = primaryButton(t("Включить", "Turn on"), action: #selector(startAgentClicked(_:)))
            views.append(uiCard([uiRow(symbol: "power", title: t("Molvy выключен", "Molvy is off"),
                                       detail: t("Горячая клавиша не работает, пока служба выключена.",
                                                 "The shortcut does not work while the service is off."),
                                       accessories: [start])]))
        } else {
            views.append(compactServiceCard())
        }

        views.append(homeChips())

        let missing = Permission.allCases.filter { !Permissions.isGranted($0) }
        if !missing.isEmpty {
            let names = missing.map(permissionTitle).joined(separator: ", ")
            let button = primaryButton(t("Выдать", "Grant"), action: #selector(openSettingsPaneClicked(_:)))
            button.tag = ControlPanelSettingsPane.permissions.rawValue
            let card = uiCard([uiRow(symbol: "exclamationmark.triangle.fill",
                                     symbolColor: MolvyBrand.warning,
                                     title: t("Осталось выдать разрешения", "Permissions still needed"),
                                     detail: names,
                                     accessories: [button])],
                              fill: MolvyBrand.warningTint, border: MolvyBrand.warning.withAlphaComponent(0.5))
            views.append(card)
        }

        let todayKey = dictationUsageDayKey(for: Date(), calendar: .current)
        let today = settings.dailyDictationUsage.first { $0.day == todayKey }
        let todayText = today.map {
            t("\($0.dictationCount) диктовок · \(formattedMinutes($0.audioSeconds)) речи · \(formattedInteger($0.characterCount)) символов",
              "\($0.dictationCount) dictations · \(formattedMinutes($0.audioSeconds)) of speech · \(formattedInteger($0.characterCount)) characters")
        } ?? t("ни одной диктовки", "no dictations yet")

        let allEntries = visibleHistoryEntries
        let entries = Array(allEntries.prefix(5))
        var rows: [NSView] = entries.enumerated().map { historyRow($0.element, index: $0.offset) }
        if rows.isEmpty {
            rows = [uiRow(symbol: nil, title: t("Здесь появятся ваши диктовки", "Your dictations will appear here"),
                          detail: t("Скажите что-нибудь — текст сохранится в истории.",
                                    "Say something and it will be kept in the history."),
                          accessories: [])]
        }
        let recent = uiColumn(spacing: 10)
        recent.addFullWidth(captionRow(t("Последние диктовки", "Recent dictations"),
                                       trailing: "\(t("Сегодня", "Today")): \(todayText)"))
        recent.addFullWidth(uiCard(rows))
        if allEntries.count > entries.count {
            let more = linkButton(t("Вся история →", "All history →"), action: #selector(selectHubSectionClicked(_:)))
            more.tag = ControlPanelHubSection.history.rawValue
            recent.addArrangedSubview(more)
        }
        views.append(recent)
        return views
    }

    func homeChips() -> NSView {
        let devices = availableAudioInputDevices()
        let micName = settings.inputDevice.isEmpty
            ? t("Системный микрофон", "System microphone")
            : (audioInputDevice(matching: settings.inputDevice, in: devices)?.name ?? settings.inputDevice)
        let row = NSStackView(views: [
            chip(symbol: "mic", title: micName, pane: .audio),
            chip(symbol: "globe", title: localizedDictationLanguageName(settings.dictationLanguage), pane: .dictation),
            chip(symbol: "cpu", title: settings.speechModelProfile.shortName, pane: .model),
            chip(symbol: "clock.arrow.circlepath",
                 title: "\(t("История", "History")): \(localizedHotkeyName(settings.configuredHistoryHotkey, language: language))",
                 pane: .shortcuts),
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    func historyViews() -> [NSView] {
        let entries = settings.recentTranscriptEntries
        let header = NSStackView(views: [
            uiLabel(t("История", "History"), size: 22, weight: .semibold),
            uiLabel(t("\(entries.count) записей", "\(entries.count) entries"), size: 12, color: MolvyBrand.inkMuted),
        ])
        header.orientation = .horizontal
        header.alignment = .firstBaseline
        header.spacing = 10

        let search = NSSearchField()
        search.placeholderString = t("Поиск по диктовкам", "Search dictations")
        search.stringValue = historyQuery
        search.sendsSearchStringImmediately = true
        search.target = self
        search.action = #selector(historySearchChanged(_:))
        search.controlSize = .large

        let historyKey = localizedHotkeyName(settings.configuredHistoryHotkey, language: language)
        let pasteKey = localizedHotkeyName(settings.configuredPasteLastHotkey, language: language)
        let hint = uiLabel(settings.pasteLastHotkeyEnabled
            ? t("\(pasteKey) вставляет последнюю диктовку, \(historyKey) открывает историю поверх приложений. Хранится только на этом Mac.",
                "\(pasteKey) pastes the last dictation, \(historyKey) opens history over any app. Kept only on this Mac.")
            : t("\(historyKey) открывает историю поверх приложений. Хранится только на этом Mac.",
                "\(historyKey) opens history over any app. Kept only on this Mac."),
            size: 12, color: MolvyBrand.inkMuted)

        let list = uiColumn(spacing: 0)
        historyListStack = list
        fillHistoryList(list)
        return [header, search, hint, list]
    }

    func fillHistoryList(_ list: NSStackView) {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let query = historyQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = visibleHistoryEntries.enumerated().filter {
            query.isEmpty || $0.element.text.localizedCaseInsensitiveContains(query)
        }
        if matches.isEmpty {
            list.addFullWidth(uiCard([uiRow(symbol: nil,
                                            title: query.isEmpty ? t("История пуста", "History is empty")
                                                                 : t("Ничего не нашлось", "Nothing found"),
                                            detail: nil, accessories: [])]))
            return
        }
        list.addFullWidth(uiCard(matches.map { historyRow($0.element, index: $0.offset, deletable: true) }))
    }

    func historyRow(_ entry: TranscriptHistoryEntry, index: Int, deletable: Bool = false) -> NSView {
        let text = uiLabel(entry.text, size: 13)
        text.maximumNumberOfLines = 3
        text.lineBreakMode = .byTruncatingTail
        text.preferredMaxLayoutWidth = 520
        text.isSelectable = true
        text.toolTip = entry.text
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let copy = iconButton("doc.on.doc", label: t("Копировать", "Copy"), action: #selector(copyHistoryEntryClicked(_:)))
        copy.identifier = NSUserInterfaceItemIdentifier(entry.id.uuidString)
        copy.setContentHuggingPriority(.required, for: .horizontal)
        var views: [NSView] = []
        if let createdAt = entry.createdAt {
            let time = uiLabel(formattedHistoryTime(createdAt), size: 12, color: MolvyBrand.inkFaint)
            time.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            time.setContentHuggingPriority(.required, for: .horizontal)
            time.widthAnchor.constraint(greaterThanOrEqualToConstant: deletable ? 96 : 44).isActive = true
            views.append(time)
        }
        views += [text, NSView(), copy]
        if deletable {
            let delete = iconButton("trash", label: t("Удалить", "Delete"), action: #selector(deleteHistoryEntryClicked(_:)))
            delete.identifier = NSUserInterfaceItemIdentifier(entry.id.uuidString)
            delete.setContentHuggingPriority(.required, for: .horizontal)
            views.append(delete)
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 12
        return row
    }

    func dictionaryViews() -> [NSView] {
        let corrections = settings.transcriptCorrections
        let title = uiLabel(t("Словарь", "Dictionary"), size: 22, weight: .semibold)
        let intro = uiLabel(t("Если Molvy пишет слово неправильно, добавьте замену: что распознаётся → как должно быть. Работает и для коротких фраз-сокращений.",
                              "If Molvy gets a word wrong, add a replacement: what it hears → what it should write. Works for short phrases too."),
                            size: 13, color: MolvyBrand.inkMuted)
        intro.preferredMaxLayoutWidth = 560

        let source = NSTextField()
        source.placeholderString = t("Распознаётся как: «молви»", "Heard as: “molvee”")
        correctionSourceField = source
        let replacement = NSTextField()
        replacement.placeholderString = t("Писать: «Molvy»", "Write: “Molvy”")
        correctionReplacementField = replacement
        for field in [source, replacement] {
            field.controlSize = .large
            field.font = .systemFont(ofSize: 13)
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        let arrow = NSImageView(image: NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil) ?? NSImage())
        arrow.contentTintColor = MolvyBrand.inkFaint
        let add = primaryButton(t("Добавить", "Add"), action: #selector(addCorrectionClicked(_:)))
        let form = NSStackView(views: [source, arrow, replacement, add])
        form.orientation = .horizontal
        form.alignment = .centerY
        form.spacing = 8
        source.widthAnchor.constraint(equalTo: replacement.widthAnchor).isActive = true

        var rows: [NSView] = corrections.enumerated().map { index, correction in
            let delete = iconButton("trash", label: t("Удалить", "Delete"), action: #selector(deleteCorrectionClicked(_:)))
            delete.tag = index
            let from = uiLabel(correction.source, size: 13, weight: .medium)
            let to = uiLabel(correction.replacement, size: 13)
            to.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let arrowSmall = NSImageView(image: NSImage(systemSymbolName: "arrow.right", accessibilityDescription: "→") ?? NSImage())
            arrowSmall.contentTintColor = MolvyBrand.inkFaint
            let row = NSStackView(views: [from, arrowSmall, to, delete])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 10
            return row
        }
        if rows.isEmpty {
            rows = [uiRow(symbol: nil, title: t("Замен пока нет", "No replacements yet"),
                          detail: t("Добавьте первую выше.", "Add the first one above."), accessories: [])]
        }
        let syncPath = settings.transcriptCorrectionsSyncFile
        let transfer = NSStackView(views: [
            linkButton(t("Импорт…", "Import…"), action: #selector(importCorrectionsFromWindowClicked(_:))),
            linkButton(t("Экспорт…", "Export…"), action: #selector(exportCorrectionsFromWindowClicked(_:))),
            syncPath.isEmpty
                ? linkButton(t("Синхронизировать через файл…", "Sync through a file…"),
                             action: #selector(setUpCorrectionsSyncFromWindowClicked(_:)))
                : linkButton(t("Остановить синхронизацию (\((syncPath as NSString).lastPathComponent))",
                               "Stop syncing (\((syncPath as NSString).lastPathComponent))"),
                             action: #selector(stopCorrectionsSyncFromWindowClicked(_:))),
        ])
        transfer.orientation = .horizontal
        transfer.spacing = 16
        return [title, intro, form, uiCard(rows), transfer]
    }

    /// Ask the running agent to perform one of its own actions (it shows the dialogs).
    func sendAgentCommand(_ command: AgentCommand) {
        guard MolvyAgentService.isAgentRunning() else {
            showError(title: t("Служба не запущена", "The service isn’t running"),
                      detail: t("Включите службу Molvy и попробуйте ещё раз.", "Turn on the Molvy service and try again."))
            return
        }
        DistributedNotificationCenter.default().postNotificationName(
            AGENT_COMMAND_NOTIFICATION, object: command.rawValue, userInfo: nil, deliverImmediately: true)
    }

    @objc func importCorrectionsFromWindowClicked(_ sender: Any?) { sendAgentCommand(.importCorrections) }
    @objc func exportCorrectionsFromWindowClicked(_ sender: Any?) { sendAgentCommand(.exportCorrections) }
    @objc func setUpCorrectionsSyncFromWindowClicked(_ sender: Any?) { sendAgentCommand(.setUpCorrectionsSync) }
    @objc func stopCorrectionsSyncFromWindowClicked(_ sender: Any?) { sendAgentCommand(.stopCorrectionsSync) }
    @objc func saveDiagnosticsFromWindowClicked(_ sender: Any?) { sendAgentCommand(.saveDiagnostics) }
    @objc func copyDiagnosticsFromWindowClicked(_ sender: Any?) { sendAgentCommand(.copyDiagnostics) }
    @objc func resetModelCacheFromWindowClicked(_ sender: Any?) { sendAgentCommand(.resetSpeechModelCache) }
    @objc func transcribeAudioFilesFromWindowClicked(_ sender: Any?) { sendAgentCommand(.transcribeAudioFiles) }

    func pasteSuffixRow() -> NSView {
        let popup = NSPopUpButton()
        popup.target = self
        popup.action = #selector(selectPasteSuffixFromWindow(_:))
        let options: [(PasteSuffix, String)] = [(.appendSpace, t("Пробел", "A space")),
                                                (.none, t("Ничего", "Nothing")),
                                                (.appendNewline, t("Новая строка", "A new line"))]
        for (value, title) in options {
            popup.addItem(withTitle: title)
            popup.lastItem?.representedObject = value.rawValue
        }
        if let item = popup.itemArray.first(where: { $0.representedObject as? String == settings.pasteSuffix.rawValue }) {
            popup.select(item)
        }
        return uiRow(symbol: "text.append", title: t("После вставки добавлять", "After pasting, add"),
                     detail: t("Чтобы следующая фраза не слиплась с предыдущей.", "So the next phrase doesn’t run into this one."),
                     accessories: [popup])
    }

    @objc func selectPasteSuffixFromWindow(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let value = PasteSuffix(rawValue: raw) else { return }
        settings.pasteSuffix = value
        _ = settings.refreshFromDisk()
        notifySettingsChanged()
    }

    func menuHistoryLimitRow() -> NSView {
        let popup = NSPopUpButton()
        popup.target = self
        popup.action = #selector(selectMenuHistoryLimit(_:))
        let options: [(RecentTranscriptLimit, String)] = [(.off, t("Не сохранять историю", "Don’t keep history")),
                                                          (.last1, t("Последнюю", "The last one")),
                                                          (.last5, t("Последние 5", "The last 5")),
                                                          (.last10, t("Последние 10", "The last 10"))]
        for (value, title) in options {
            popup.addItem(withTitle: title)
            popup.lastItem?.representedObject = value.rawValue
        }
        if let item = popup.itemArray.first(where: { $0.representedObject as? String == settings.recentTranscriptLimit.rawValue }) {
            popup.select(item)
        }
        return uiRow(symbol: "menubar.rectangle", title: t("В меню Molvy показывать", "Show in the Molvy menu"),
                     detail: t("«Не сохранять» выключает историю и удаляет сохранённые диктовки.",
                               "“Don’t keep history” turns history off and deletes saved dictations."),
                     accessories: [popup])
    }

    @objc func selectMenuHistoryLimit(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let value = RecentTranscriptLimit(rawValue: raw) else { return }
        settings.recentTranscriptLimit = value
        _ = settings.refreshFromDisk()
        notifySettingsChanged()
        lastRenderFingerprint = ""
        refresh(force: true)
    }

    func statsViews() -> [NSView] {
        let snapshot = lastSevenCompletedDictationUsage(settings.dailyDictationUsage,
                                                        referenceDate: Date(),
                                                        calendar: .current)
        let title = uiLabel(t("Статистика", "Statistics"), size: 22, weight: .semibold)
        let subtitle = uiLabel(t("Последние 7 полных дней", "Last 7 complete days"), size: 12, color: MolvyBrand.inkMuted)
        let tiles = NSStackView(views: [
            statTile(t("Диктовок", "Dictations"), formattedInteger(snapshot.totalDictations)),
            statTile(t("Символов", "Characters"), formattedInteger(snapshot.totalCharacters)),
            statTile(t("Время речи", "Speaking time"), formattedMinutes(snapshot.totalAudioSeconds)),
            statTile(t("Распознавание", "Recognition"),
                     snapshot.realtimeSpeedRatio > 0
                        ? t("в \(formattedDecimal(snapshot.realtimeSpeedRatio))× быстрее речи",
                            "\(formattedDecimal(snapshot.realtimeSpeedRatio))× faster than speech")
                        : "—"),
        ])
        tiles.orientation = .horizontal
        tiles.distribution = .fillEqually
        tiles.spacing = 12

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language == .russian ? "ru_RU" : "en_US")
        formatter.dateFormat = "EE"
        let chart = MolvyBarChartView()
        chart.values = snapshot.days.map { Double($0.usage.characterCount) }
        chart.labels = snapshot.days.map { formatter.string(from: $0.date) }
        chart.heightAnchor.constraint(equalToConstant: 150).isActive = true
        let chartColumn = uiColumn(spacing: 12, insets: NSEdgeInsets(top: 16, left: 18, bottom: 14, right: 18))
        chartColumn.addFullWidth(sectionCaption(t("Символов по дням", "Characters per day")))
        chartColumn.addFullWidth(chart)
        let chartCard = MolvySurfaceView(fill: MolvyBrand.surface1, border: MolvyBrand.hairline, radius: 14)
        chartColumn.translatesAutoresizingMaskIntoConstraints = false
        pin(chartColumn, inside: chartCard, horizontal: 0, vertical: 0)

        let header = uiColumn(spacing: 2)
        header.addFullWidth(title)
        header.addFullWidth(subtitle)
        return [header, tiles, chartCard]
    }

    func statTile(_ title: String, _ value: String) -> NSView {
        let column = uiColumn(spacing: 2, insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
        column.addFullWidth(uiLabel(title, size: 12, color: MolvyBrand.inkMuted))
        let number = uiLabel(value, size: 22, weight: .semibold)
        number.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        column.addFullWidth(number)
        let card = MolvySurfaceView(fill: MolvyBrand.surface1, border: MolvyBrand.hairline, radius: 14)
        column.translatesAutoresizingMaskIntoConstraints = false
        pin(column, inside: card, horizontal: 0, vertical: 0)
        return card
    }

    // MARK: - Settings sheet

    func makeSettingsOverlay(_ pane: ControlPanelSettingsPane) -> NSView {
        let scrim = MolvySurfaceView(fill: MolvyBrand.scrim)
        let sheet = MolvySurfaceView(fill: MolvyBrand.surface0, border: MolvyBrand.hairline, radius: 14)
        sheet.shadow = {
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 30
            shadow.shadowOffset = NSSize(width: 0, height: -12)
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
            return shadow
        }()
        scrim.addSubview(sheet)

        let nav = MolvySurfaceView(fill: MolvyBrand.sidebar)
        let navStack = NSStackView()
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 2
        navStack.translatesAutoresizingMaskIntoConstraints = false
        navStack.addArrangedSubview(padded(uiLabel(t("Настройки", "Settings"), size: 15, weight: .semibold),
                                           horizontal: 10, vertical: 0))
        navStack.setCustomSpacing(12, after: navStack.arrangedSubviews[0])
        let items: [(ControlPanelSettingsPane, String, String, String)] = [
            (.general, "slider.horizontal.3", "Основные", "General"),
            (.shortcuts, "command", "Клавиши", "Shortcuts"),
            (.dictation, "mic", "Диктовка", "Dictation"),
            (.audio, "speaker.wave.2", "Звук", "Audio"),
            (.indicator, "capsule", "Индикатор", "Indicator"),
            (.model, "cpu", "Модель", "Model"),
            (.permissions, "lock.shield", "Разрешения", "Permissions"),
            (.about, "info.circle", "О Molvy", "About Molvy"),
        ]
        for (item, symbol, ru, en) in items {
            if item == .permissions {
                let divider = MolvySurfaceView(fill: MolvyBrand.hairline)
                divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
                navStack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
                navStack.setCustomSpacing(8, after: navStack.arrangedSubviews[navStack.arrangedSubviews.count - 2])
                navStack.setCustomSpacing(8, after: divider)
            }
            let view = navItem(title: t(ru, en), symbol: symbol, selected: pane == item,
                               action: #selector(selectSettingsPaneClicked(_:)), tag: item.rawValue)
            navStack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
        }
        nav.addSubview(navStack)
        sheet.addSubview(nav)

        let column = uiColumn(spacing: 16, insets: NSEdgeInsets(top: 22, left: 28, bottom: 28, right: 28))
        var paneViews = settingsPaneViews(pane)
        // Invalid settings are not saved; say so on every pane, not only on Shortcuts.
        if pane != .shortcuts, let draft = settingsDraft, let message = settingsValidationMessage(draft) {
            let link = linkButton(t("Открыть «Клавиши»", "Open Shortcuts"), action: #selector(selectSettingsPaneClicked(_:)))
            link.tag = ControlPanelSettingsPane.shortcuts.rawValue
            paneViews.insert(uiCard([uiRow(symbol: "exclamationmark.triangle.fill", symbolColor: MolvyBrand.danger,
                                           title: t("Изменения не сохраняются", "Changes are not saved"),
                                           detail: message, accessories: [link])]), at: 1)
        }
        paneViews.forEach { column.addFullWidth($0) }
        limitWrappingLabels(in: column, to: 250)
        let scroll = scrollContainer(for: column)
        settingsScrollView = scroll
        sheet.addSubview(scroll)

        let close = iconButton("xmark", label: t("Закрыть", "Close"), action: #selector(closeSettingsClicked(_:)))
        close.keyEquivalent = "\u{1b}"
        close.translatesAutoresizingMaskIntoConstraints = false
        sheet.addSubview(close)

        NSLayoutConstraint.activate([
            sheet.centerXAnchor.constraint(equalTo: scrim.centerXAnchor),
            sheet.centerYAnchor.constraint(equalTo: scrim.centerYAnchor, constant: 8),
            sheet.widthAnchor.constraint(equalToConstant: 780),
            sheet.heightAnchor.constraint(equalToConstant: 540),
            nav.leadingAnchor.constraint(equalTo: sheet.leadingAnchor),
            nav.topAnchor.constraint(equalTo: sheet.topAnchor),
            nav.bottomAnchor.constraint(equalTo: sheet.bottomAnchor),
            nav.widthAnchor.constraint(equalToConstant: 196),
            navStack.leadingAnchor.constraint(equalTo: nav.leadingAnchor, constant: 10),
            navStack.trailingAnchor.constraint(equalTo: nav.trailingAnchor, constant: -10),
            navStack.topAnchor.constraint(equalTo: nav.topAnchor, constant: 22),
            scroll.leadingAnchor.constraint(equalTo: nav.trailingAnchor),
            scroll.trailingAnchor.constraint(equalTo: sheet.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: sheet.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: sheet.bottomAnchor),
            close.topAnchor.constraint(equalTo: sheet.topAnchor, constant: 12),
            close.trailingAnchor.constraint(equalTo: sheet.trailingAnchor, constant: -12),
        ])
        return scrim
    }

    func settingsPaneViews(_ pane: ControlPanelSettingsPane) -> [NSView] {
        let draft = settingsDraft ?? ControlPanelSettingsDraft(settings: settings)
        switch pane {
        case .general:
            return [paneTitle(t("Основные", "General")), uiCard([
                uiRow(symbol: "textformat", title: t("Язык интерфейса", "Interface language"), detail: nil,
                      accessories: [languageSegments()]),
                serviceRow(),
            ])]
        case .shortcuts:
            var views: [NSView] = [paneTitle(t("Клавиши", "Shortcuts"))]
            if let message = settingsValidationMessage(draft) {
                views.append(uiLabel(message, size: 12, weight: .medium, color: MolvyBrand.danger))
            }
            views.append(uiCard([
                hotkeyRow(title: t("Диктовка", "Dictation"), shortcut: draft.dictationHotkey, kind: .dictation,
                          toolTip: t("Начать запись. Повторное нажатие завершает её выбранным способом.",
                                     "Start recording. Press again to finish using the selected action.")),
                primaryCompletionBehaviorRow(draft),
                alternateCompletionRow(draft),
                enterDelayRow(draft),
            ]))
            views.append(uiCard([
                hotkeyRow(title: t("Окно истории", "History window"), shortcut: draft.historyHotkey, kind: .history,
                          toolTip: t("Открыть или закрыть последние транскрипции.",
                                     "Open or close recent transcriptions.")),
                pasteLastRow(draft),
                uiRow(symbol: nil, title: t("Отменить запись", "Cancel recording"),
                      detail: t("Во время записи. Текст не вставится.", "While recording. Nothing is inserted."),
                      accessories: [keyCap("Esc", size: 12)]),
            ]))
            return views
        case .dictation:
            let languagePopup = NSPopUpButton()
            languagePopup.target = self
            languagePopup.action = #selector(selectDictationLanguage(_:))
            for option in DictationLanguage.allCases {
                languagePopup.addItem(withTitle: localizedDictationLanguageName(option))
                languagePopup.lastItem?.representedObject = option.rawValue
            }
            if let item = languagePopup.itemArray.first(where: { $0.representedObject as? String == settings.dictationLanguage.rawValue }) {
                languagePopup.select(item)
            }
            return [paneTitle(t("Диктовка", "Dictation")),
                    uiCard([uiRow(symbol: "globe", title: t("Язык речи", "Speech language"),
                                  detail: t("Если говорите на одном языке, выберите его — так точнее.",
                                            "If you speak one language, pick it for better accuracy."),
                                  accessories: [languagePopup])]),
                    sectionCaption(t("Текст", "Text")),
                    uiCard([removeFinalPeriodRow(draft),
                            pasteSuffixRow(),
                            toggleRow(title: t("Убирать слова-паразиты", "Remove filler words"),
                                      detail: t("«Эм», «ну», «uh», «um» и похожие вставки.",
                                                "“Um”, “uh” and similar fillers."),
                                      option: .removeFillerWords, isOn: draft.removeFillerWords)]),
                    sectionCaption(t("ИИ-правка", "AI cleanup")),
                    uiCard([aiCleanupSection(draft)]),
                    sectionCaption(t("История", "History")),
                    uiCard([menuHistoryLimitRow(), historyRetentionRow()])]
        case .audio:
            return [paneTitle(t("Звук", "Audio")),
                    uiCard([microphoneSettingsRow(draft), micTestRow()]),
                    uiCard([toggleRow(title: t("Звуки начала и конца", "Start and stop sounds"),
                                      detail: t("Короткий сигнал при старте, завершении и ошибке.",
                                                "A short cue when recording starts, stops, or fails."),
                                      option: .feedbackSounds, isOn: draft.playFeedbackSounds),
                            toggleRow(title: t("Приглушать звук Mac", "Mute the Mac while recording"),
                                      detail: t("Музыка и видео затихают, пока вы говорите.",
                                                "Music and video go quiet while you speak."),
                                      option: .muteWhileRecording, isOn: draft.muteWhileRecording)])]
        case .indicator:
            return [paneTitle(t("Индикатор", "Indicator")),
                    uiCard([toggleRow(title: t("Показывать индикатор", "Show the indicator"),
                                      detail: t("Капсула во время записи и распознавания.",
                                                "A capsule while recording and transcribing."),
                                      option: .showWaveform, isOn: draft.showRecordingWaveform),
                            idleIndicatorRow(enabled: draft.showRecordingWaveform && draft.hudAnimationStyle == .molvy),
                            popupRow(title: t("Вид", "Style"),
                                     detail: t("Как выглядит индикатор во время записи.", "How the indicator looks."),
                                     selectedValue: draft.hudAnimationStyle.rawValue,
                                     options: RecordingHUDAnimationStyle.allCases.map { (localizedHUDAnimationName($0), $0.rawValue) },
                                     action: #selector(selectRecordingHUDAnimationStyle(_:))),
                            popupRow(title: t("Размер", "Size"), detail: "",
                                     selectedValue: draft.hudSize.rawValue,
                                     options: RecordingHUDSize.allCases.map { (localizedHUDSizeName($0), $0.rawValue) },
                                     action: #selector(selectRecordingHUDSize(_:)))]),
                    uiCard([popupRow(title: t("Цвет записи", "Recording colour"), detail: "",
                                     selectedValue: draft.recordingColor.rawValue,
                                     options: RecordingHUDAccentColor.allCases.map { (localizedColorName($0), $0.rawValue) },
                                     action: #selector(selectRecordingHUDRecordingColor(_:))),
                            popupRow(title: t("Цвет распознавания", "Transcribing colour"), detail: "",
                                     selectedValue: draft.transcribingColor.rawValue,
                                     options: RecordingHUDAccentColor.allCases.map { (localizedColorName($0), $0.rawValue) },
                                     action: #selector(selectRecordingHUDTranscribingColor(_:))),
                            popupRow(title: t("Фон", "Background"), detail: "",
                                     selectedValue: draft.backgroundStyle.rawValue,
                                     options: RecordingHUDBackgroundStyle.allCases.map { (localizedBackgroundName($0), $0.rawValue) },
                                     action: #selector(selectRecordingHUDBackgroundStyle(_:)))])]
        case .model:
            return [paneTitle(t("Модель распознавания", "Speech model")),
                    uiLabel(t("Распознавание идёт на вашем Mac, без интернета.", "Recognition runs on your Mac, offline."),
                            size: 12, color: MolvyBrand.inkMuted),
                    uiCard([speechModelRow(draft)]),
                    uiCard([audioFileOutputDirectoryRow(draft)])]
        case .permissions:
            let rows = Permission.allCases.map(permissionPaneRow)
            return [paneTitle(t("Разрешения macOS", "macOS permissions")),
                    uiLabel(t("Нужны один раз. Molvy слушает микрофон только во время записи.",
                              "Needed once. Molvy listens to the microphone only while recording."),
                            size: 12, color: MolvyBrand.inkMuted),
                    uiCard(rows),
                    uiCard([permissionsRecoveryRow()])]
        case .about:
            let presentation = compactUpdatePresentation()
            var accessories: [NSView] = []
            if let title = presentation.buttonTitle, let action = presentation.action {
                accessories.append(panelButton(title, action: action, enabled: presentation.buttonEnabled,
                                               toolTip: presentation.buttonToolTip))
            }
            let updates = NSSwitch()
            updates.state = settings.checkForUpdates ? .on : .off
            updates.target = self
            updates.action = #selector(toggleCheckForUpdates(_:))
            let header = NSStackView(views: [MolvyMarkView(height: 26),
                                             uiLabel("Molvy \(currentBundleVersion())", size: 18, weight: .semibold)])
            header.orientation = .horizontal
            header.alignment = .centerY
            header.spacing = 12
            return [header,
                    uiLabel(t("Диктовка на вашем Mac. Голос никуда не уходит.",
                              "Dictation on your Mac. Your voice stays on it."),
                            size: 13, color: MolvyBrand.inkMuted),
                    uiCard([uiRow(symbol: presentation.symbol, symbolColor: presentation.color,
                                  title: presentation.title, detail: presentation.detail, accessories: accessories),
                            uiRow(symbol: nil, title: t("Проверять обновления автоматически", "Check for updates automatically"),
                                  detail: nil, accessories: [updates])]),
                    sectionCaption(t("Поддержка", "Support")),
                    uiCard([uiRow(symbol: "stethoscope", title: t("Диагностика", "Diagnostics"),
                                  detail: t("Версия, модель и ошибки — без текстов диктовок.",
                                            "Version, model and errors — no dictation text."),
                                  accessories: [panelButton(t("Скопировать", "Copy"), action: #selector(copyDiagnosticsFromWindowClicked(_:))),
                                                panelButton(t("Сохранить…", "Save…"), action: #selector(saveDiagnosticsFromWindowClicked(_:)))]),
                            uiRow(symbol: "arrow.clockwise", title: t("Скачать модель заново", "Download the model again"),
                                  detail: t("Если распознавание сломалось: кэш удаляется, модель скачивается и проверяется.",
                                            "If recognition broke: the cache is deleted, the model is downloaded and verified."),
                                  accessories: [panelButton(t("Сбросить…", "Reset…"), action: #selector(resetModelCacheFromWindowClicked(_:)))])]),
                    uiLabel(t("Molvy основан на SuperDictate и Parakey (Richard Courtman). Открытый код, лицензия MIT.",
                              "Molvy is based on SuperDictate and Parakey by Richard Courtman. Open source, MIT licence."),
                            size: 12, color: MolvyBrand.inkFaint)]
        }
    }

    func serviceRow() -> NSView {
        let running = MolvyAgentService.isAgentRunning()
        let toggle = NSSwitch()
        toggle.state = (running || serviceOperation == .starting) && serviceOperation != .stopping ? .on : .off
        toggle.isEnabled = serviceOperation == nil
        toggle.target = self
        toggle.action = #selector(toggleServiceSwitch(_:))
        var accessories: [NSView] = []
        if running {
            accessories.append(panelButton(t("Перезапустить", "Restart"), action: #selector(restartAgentClicked(_:)),
                                           enabled: serviceOperation == nil))
        }
        accessories.append(toggle)
        return uiRow(symbol: "power", title: t("Molvy работает в фоне", "Molvy runs in the background"),
                     detail: t("Горячая клавиша работает, пока служба включена. Запускается вместе с macOS.",
                               "The shortcut works while the service is on. Starts with macOS."),
                     accessories: accessories)
    }

    func permissionPaneRow(_ permission: Permission) -> NSView {
        let granted = Permissions.isGranted(permission)
        let symbol: String
        switch permission {
        case .microphone: symbol = "mic"
        case .accessibility: symbol = "accessibility"
        case .inputMonitoring: symbol = "keyboard"
        }
        var accessories: [NSView] = [badge(granted ? t("Выдано", "Granted") : t("Нужно", "Needed"),
                                           color: granted ? MolvyBrand.success : MolvyBrand.warning)]
        if !granted {
            let title = (permissionClickCount[permission] ?? 0) >= 1
                ? t("Открыть настройки", "Open Settings") : t("Разрешить", "Grant")
            let button = primaryButton(title, action: #selector(grantPermissionClicked(_:)))
            button.tag = Permission.allCases.firstIndex(of: permission) ?? -1
            button.isEnabled = serviceOperation == nil
            accessories.append(button)
        }
        return uiRow(symbol: symbol, title: permissionTitle(permission), detail: permissionDetail(permission),
                     accessories: accessories)
    }

    func languageSegments() -> NSView {
        let control = NSSegmentedControl(labels: ["Русский", "English"], trackingMode: .selectOne,
                                         target: self, action: #selector(selectInterfaceLanguage(_:)))
        control.selectedSegment = language == .russian ? 0 : 1
        return control
    }

    // MARK: - Actions

    @objc func selectHubSectionClicked(_ sender: NSButton) {
        guard let section = ControlPanelHubSection(rawValue: sender.tag) else { return }
        if settingsPane != nil { closeSettings() }
        hubSection = section
        lastRenderFingerprint = ""
        refresh(force: true)
    }

    @objc func openSettingsPaneClicked(_ sender: NSButton) {
        openSettings(ControlPanelSettingsPane(rawValue: sender.tag) ?? .general)
    }

    @objc func selectSettingsPaneClicked(_ sender: NSButton) {
        openSettings(ControlPanelSettingsPane(rawValue: sender.tag) ?? .general)
    }

    @objc func closeSettingsClicked(_ sender: Any?) {
        closeSettings()
        lastRenderFingerprint = ""
        refresh(force: true)
    }

    func openSettings(_ pane: ControlPanelSettingsPane) {
        if pane != .audio { stopMicTest() }
        captureAISettingsFields()
        if settingsDraft == nil { settingsDraft = ControlPanelSettingsDraft(settings: settings) }
        settingsPane = pane
        settingsWindow = window
        lastRenderFingerprint = ""
        refresh(force: true)
    }

    func closeSettings() {
        stopMicTest()
        captureAISettingsFields()
        applySettingsDraft()
        hotkeyRecorder?.cancel()
        hotkeyRecorder = nil
        settingsPane = nil
        settingsWindow = nil
        settingsDraft = nil
        pendingAIKey = ""
        aiKeyField = nil
        aiBaseURLField = nil
        aiModelField = nil
        settingsScrollView = nil
    }

    @objc func historySearchChanged(_ sender: NSSearchField) {
        historyQuery = sender.stringValue
        if let list = historyListStack { fillHistoryList(list) }
    }

    /// History as shown: the file's entries minus deletes still on their way to the agent.
    var visibleHistoryEntries: [TranscriptHistoryEntry] {
        let entries = settings.recentTranscriptEntries
        let ids = Set(entries.map(\.id))
        pendingDeletedHistoryIDs.formIntersection(ids)
        return entries.filter { !pendingDeletedHistoryIDs.contains($0.id) }
    }

    @objc func copyHistoryEntryClicked(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let entry = visibleHistoryEntries.first(where: { $0.id.uuidString == raw }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
    }

    @objc func addCorrectionClicked(_ sender: Any?) {
        let source = correctionSourceField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let replacement = correctionReplacementField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !source.isEmpty, !replacement.isEmpty else {
            NSSound.beep()
            return
        }
        var corrections = settings.transcriptCorrections.filter {
            $0.source.caseInsensitiveCompare(source) != .orderedSame
        }
        corrections.append(TranscriptCorrection(source: source, replacement: replacement))
        storeCorrections(corrections)
    }

    @objc func deleteCorrectionClicked(_ sender: NSButton) {
        var corrections = settings.transcriptCorrections
        guard corrections.indices.contains(sender.tag) else { return }
        corrections.remove(at: sender.tag)
        storeCorrections(corrections)
    }

    func storeCorrections(_ corrections: [TranscriptCorrection]) {
        if let error = settings.storeTranscriptCorrections(corrections) {
            showError(title: t("Не удалось сохранить замену", "Could not save the replacement"),
                      detail: error.localizedDescription)
            return
        }
        _ = settings.refreshFromDisk()
        notifySettingsChanged()
        lastRenderFingerprint = ""
        refresh(force: true)
    }

    func historyRetentionRow() -> NSView {
        let popup = NSPopUpButton()
        popup.target = self
        popup.action = #selector(selectHistoryRetention(_:))
        for option in TranscriptHistoryRetention.allCases {
            popup.addItem(withTitle: option.title(language: language))
            popup.lastItem?.tag = option.rawValue
        }
        popup.selectItem(withTag: settings.historyRetention.rawValue)
        return uiRow(symbol: "clock.arrow.circlepath", title: t("Хранить историю", "Keep history"),
                     detail: t("Диктовки хранятся только на этом Mac, в закрытом файле. Старые удаляются автоматически.",
                               "Dictations stay on this Mac in a private file. Older ones are removed automatically."),
                     accessories: [popup])
    }

    @objc func selectHistoryRetention(_ sender: NSPopUpButton) {
        guard let value = TranscriptHistoryRetention(rawValue: sender.selectedTag()) else { return }
        settings.historyRetention = value
        _ = settings.refreshFromDisk()
        notifySettingsChanged()
        lastRenderFingerprint = ""
        refresh(force: true)
    }

    @objc func selectDictationLanguage(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let value = DictationLanguage(rawValue: raw) else { return }
        settings.dictationLanguage = value
        _ = settings.refreshFromDisk()
        notifySettingsChanged()
        lastRenderFingerprint = ""
        refresh(force: true)
    }

    @objc func toggleCheckForUpdates(_ sender: NSSwitch) {
        settings.checkForUpdates = sender.state == .on
        _ = settings.refreshFromDisk()
        notifySettingsChanged()
    }

    @objc func toggleServiceSwitch(_ sender: NSSwitch) {
        if sender.state == .on {
            startAgentClicked(NSButton())
        } else {
            stopAgentClicked(NSButton())
            lastRenderFingerprint = ""
            refresh(force: true)
        }
    }

    func pasteLastRow(_ draft: ControlPanelSettingsDraft) -> NSView {
        let toggle = NSSwitch()
        toggle.state = draft.pasteLastEnabled ? .on : .off
        toggle.isEnabled = serviceOperation == nil
        toggle.target = self
        toggle.action = #selector(togglePasteLastEnabled(_:))
        let button = panelButton(localizedHotkeyName(draft.pasteLastHotkey, language: language),
                                 action: #selector(recordDictationShortcutClicked(_:)),
                                 enabled: draft.pasteLastEnabled && serviceOperation == nil,
                                 toolTip: t("Изменить сочетание", "Change the shortcut"))
        button.tag = ControlPanelShortcutKind.pasteLast.rawValue
        button.widthAnchor.constraint(equalToConstant: 200).isActive = true
        return uiRow(symbol: nil, title: t("Вставить последнюю диктовку", "Paste last transcript"),
                     detail: t("Ещё раз вставляет последний текст в активное поле.",
                               "Inserts the latest text into the focused field again."),
                     accessories: [toggle, button])
    }

    func micTestRow() -> NSView {
        let meter = MicLevelMeterView()
        meter.widthAnchor.constraint(equalToConstant: 126).isActive = true
        meter.heightAnchor.constraint(equalToConstant: 12).isActive = true
        micLevelMeter = micTester == nil ? nil : meter
        let testing = micTester != nil
        let button = panelButton(testing ? t("Стоп", "Stop") : t("Проверить", "Test"),
                                 action: #selector(micTestClicked(_:)))
        return uiRow(symbol: nil, title: t("Проверка микрофона", "Microphone check"),
                     detail: testing ? t("Скажите что-нибудь — полоска должна двигаться.",
                                         "Say something — the bar should move.")
                                     : t("Звук никуда не записывается.", "Nothing is recorded."),
                     accessories: [meter, button])
    }

    func idleIndicatorRow(enabled: Bool) -> NSView {
        let toggle = NSSwitch()
        toggle.state = settings.showIdleRecordingHUD ? .on : .off
        toggle.isEnabled = enabled
        toggle.target = self
        toggle.action = #selector(toggleIdleIndicator(_:))
        return uiRow(symbol: nil, title: t("Показывать в покое", "Show when idle"),
                     detail: t("Маленькая капсула внизу экрана между диктовками. Только для «Капсулы Molvy».",
                               "A small capsule at the bottom of the screen between dictations. Molvy capsule only."),
                     accessories: [toggle])
    }

    @objc func toggleIdleIndicator(_ sender: NSSwitch) {
        settings.showIdleRecordingHUD = sender.state == .on
        _ = settings.refreshFromDisk()
        notifySettingsChanged()
    }

    @objc func togglePasteLastEnabled(_ sender: NSSwitch) {
        var draft = settingsDraft ?? ControlPanelSettingsDraft(settings: settings)
        draft.pasteLastEnabled = sender.state == .on
        settingsDraft = draft
        refreshSettingsWindow()
    }

    @objc func deleteHistoryEntryClicked(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw) else { return }
        if MolvyAgentService.isAgentRunning() {
            // The agent owns the file while it runs; writing here could race its next append.
            pendingDeletedHistoryIDs.insert(id)
            DistributedNotificationCenter.default().postNotificationName(
                HISTORY_DELETE_NOTIFICATION, object: id.uuidString, userInfo: nil, deliverImmediately: true)
        } else {
            settings.recentTranscriptEntries = settings.recentTranscriptEntries.filter { $0.id != id }
        }
        lastRenderFingerprint = ""
        refresh(force: true)
    }

    @objc func micTestClicked(_ sender: NSButton) {
        if micTester != nil {
            stopMicTest()
            refreshSettingsWindow()
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard granted, let self else { return }
                    self.micTestClicked(sender)
                }
            }
            return
        default:
            showError(title: t("Нет доступа к микрофону", "No microphone access"),
                      detail: t("Разрешите Molvy доступ к микрофону в разделе «Разрешения».",
                                "Allow microphone access for Molvy in Permissions."))
            return
        }
        let draft = settingsDraft ?? ControlPanelSettingsDraft(settings: settings)
        let deviceID = draft.inputDevicePreference.isEmpty ? nil
            : audioInputDevice(matching: draft.inputDevicePreference)?.id
        let tester = MicLevelTester()
        do {
            try tester.start(deviceID: deviceID) { [weak self] level in
                Task { @MainActor in self?.micLevelMeter?.level = CGFloat(level) }
            }
        } catch {
            showError(title: t("Не удалось проверить микрофон", "Microphone check failed"),
                      detail: error.localizedDescription)
            return
        }
        micTester = tester
        let stop = DispatchWorkItem { [weak self] in
            guard let self, self.micTester === tester else { return }
            self.stopMicTest()
            self.refreshSettingsWindow()
        }
        micTestStopWorkItem = stop
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: stop)
        refreshSettingsWindow()
    }

    func stopMicTest() {
        micTestStopWorkItem?.cancel()
        micTestStopWorkItem = nil
        micTester?.stop()
        micTester = nil
        micLevelMeter = nil
    }

    func formattedHistoryTime(_ date: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language == .russian ? "ru_RU" : "en_US")
        if calendar.isDateInToday(date) {
            formatter.dateFormat = "HH:mm"
            return formatter.string(from: date)
        }
        if calendar.isDateInYesterday(date) {
            formatter.dateFormat = "HH:mm"
            return t("вчера ", "yesterday ") + formatter.string(from: date)
        }
        formatter.dateFormat = language == .russian ? "d MMM, HH:mm" : "MMM d, HH:mm"
        return formatter.string(from: date)
    }

    // MARK: - Building blocks

    func uiLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                 color: NSColor = MolvyBrand.ink) -> NSTextField {
        panelLabel(text, size: size, weight: weight, color: color)
    }

    func uiColumn(spacing: CGFloat, insets: NSEdgeInsets = NSEdgeInsets()) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.edgeInsets = insets
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    func padded(_ view: NSView, horizontal: CGFloat, vertical: CGFloat) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        view.translatesAutoresizingMaskIntoConstraints = false
        pin(view, inside: container, horizontal: horizontal, vertical: vertical)
        return container
    }

    func scrollContainer(for column: NSStackView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let document = SettingsDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(column)
        scroll.documentView = document
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            column.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            column.topAnchor.constraint(equalTo: document.topAnchor),
            column.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
        return scroll
    }

    /// A card of rows separated by hairlines.
    func uiCard(_ rows: [NSView], fill: NSColor = MolvyBrand.surface1,
                border: NSColor = MolvyBrand.hairline) -> NSView {
        let card = MolvySurfaceView(fill: fill, border: border, radius: 14)
        let stack = uiColumn(spacing: 0)
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let rule = MolvySurfaceView(fill: MolvyBrand.hairline)
                rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
                stack.addFullWidth(rule)
            }
            stack.addFullWidth(padded(row, horizontal: 16, vertical: 11))
        }
        pin(stack, inside: card, horizontal: 0, vertical: 0)
        return card
    }

    func uiRow(symbol: String?, symbolColor: NSColor = MolvyBrand.inkMuted, title: String, detail: String?,
               accessories: [NSView]) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        if let symbol {
            let icon = panelSymbol(symbol, color: symbolColor, description: nil, pointSize: 14)
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            row.addArrangedSubview(icon)
        }
        let text = NSStackView()
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.addArrangedSubview(uiLabel(title, size: 13, weight: .medium))
        if let detail, !detail.isEmpty {
            let label = uiLabel(detail, size: 12, color: MolvyBrand.inkMuted)
            label.preferredMaxLayoutWidth = 360
            text.addArrangedSubview(label)
        }
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(text)
        row.addArrangedSubview(NSView())
        for accessory in accessories {
            accessory.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(accessory)
        }
        return row
    }

    func paneTitle(_ text: String) -> NSView {
        uiLabel(text, size: 18, weight: .semibold)
    }

    func sectionCaption(_ text: String) -> NSTextField {
        let label = uiLabel(text.uppercased(), size: 11, weight: .semibold, color: MolvyBrand.inkMuted)
        label.attributedStringValue = NSAttributedString(string: text.uppercased(), attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: MolvyBrand.inkMuted,
            .kern: 0.6,
        ])
        return label
    }

    func captionRow(_ caption: String, trailing: String) -> NSView {
        let row = NSStackView(views: [sectionCaption(caption), NSView(),
                                      uiLabel(trailing, size: 12, color: MolvyBrand.inkMuted)])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        return row
    }

    func navItem(title: String, symbol: String, selected: Bool, action: Selector, tag: Int) -> NSView {
        let background = MolvySurfaceView(fill: selected ? MolvyBrand.accentTint : nil, radius: 8)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
        let button = NSButton(title: title, image: image ?? NSImage(), target: self, action: action)
        button.tag = tag
        button.isBordered = false
        button.imagePosition = .imageLeading
        button.alignment = .left
        button.imageHugsTitle = true
        button.contentTintColor = selected ? MolvyBrand.accentText : MolvyBrand.inkMuted
        button.attributedTitle = NSAttributedString(string: " " + title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .regular),
            .foregroundColor: selected ? MolvyBrand.accentText : MolvyBrand.ink,
        ])
        button.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(button)
        NSLayoutConstraint.activate([
            background.heightAnchor.constraint(equalToConstant: 30),
            button.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 10),
            button.trailingAnchor.constraint(lessThanOrEqualTo: background.trailingAnchor, constant: -8),
            button.centerYAnchor.constraint(equalTo: background.centerYAnchor),
        ])
        // The whole row is clickable, not only the label.
        let hit = NSButton(title: "", target: self, action: action)
        hit.tag = tag
        hit.isBordered = false
        hit.setAccessibilityElement(false)
        hit.translatesAutoresizingMaskIntoConstraints = false
        pin(hit, inside: background, horizontal: 0, vertical: 0)
        return background
    }

    func chip(symbol: String, title: String, pane: ControlPanelSettingsPane) -> NSView {
        let background = MolvySurfaceView(fill: MolvyBrand.surface1, border: MolvyBrand.hairline, radius: 15)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        let button = NSButton(title: title, image: image ?? NSImage(), target: self,
                              action: #selector(openSettingsPaneClicked(_:)))
        button.tag = pane.rawValue
        button.isBordered = false
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.contentTintColor = MolvyBrand.inkMuted
        button.attributedTitle = NSAttributedString(string: " " + title, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: MolvyBrand.ink,
        ])
        button.lineBreakMode = .byTruncatingTail
        button.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(button)
        NSLayoutConstraint.activate([
            background.heightAnchor.constraint(equalToConstant: 30),
            button.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 11),
            button.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -12),
            button.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 220),
        ])
        return background
    }

    func keyCap(_ text: String, size: CGFloat) -> NSView {
        let cap = MolvySurfaceView(fill: MolvyBrand.surface1, border: MolvyBrand.hairline, radius: 6)
        let label = uiLabel(text, size: size)
        label.font = .monospacedSystemFont(ofSize: size, weight: .medium)
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        pin(label, inside: cap, horizontal: size * 0.6, vertical: size * 0.3)
        cap.setContentHuggingPriority(.required, for: .horizontal)
        return cap
    }

    func badge(_ text: String, color: NSColor) -> NSView {
        let pill = MolvySurfaceView(fill: MolvyBrand.surface2, radius: 11)
        let dot = MolvySurfaceView(fill: color, radius: 3.5)
        dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        let row = NSStackView(views: [dot, uiLabel(text, size: 12, weight: .medium, color: color)])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        pin(row, inside: pill, horizontal: 9, vertical: 3)
        return pill
    }

    func primaryButton(_ title: String, action: Selector) -> NSButton {
        let button = panelButton(title, action: action)
        button.bezelColor = MolvyBrand.accent
        return button
    }

    func linkButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.isBordered = false
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: MolvyBrand.accentText,
        ])
        return button
    }

    func iconButton(_ symbol: String, label: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
        let button = NSButton(image: image ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.contentTintColor = MolvyBrand.inkMuted
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return button
    }

    func localizedDictationLanguageName(_ value: DictationLanguage) -> String {
        dictationLanguageDisplayName(value, language: language)
    }

    func formattedInteger(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: language == .russian ? "ru_RU" : "en_US")
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    func formattedDecimal(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        formatter.locale = Locale(identifier: language == .russian ? "ru_RU" : "en_US")
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.1f", value)
    }

    func formattedMinutes(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes >= 60 {
            return t("\(minutes / 60) ч \(minutes % 60) мин", "\(minutes / 60) h \(minutes % 60) min")
        }
        if seconds > 0 && minutes == 0 { return t("< 1 мин", "< 1 min") }
        return t("\(minutes) мин", "\(minutes) min")
    }
}

extension NSStackView {
    /// Adds a view that spans the stack's width (minus its side insets).
    func addFullWidth(_ view: NSView) {
        addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: widthAnchor,
                                    constant: -(edgeInsets.left + edgeInsets.right)).isActive = true
    }
}
