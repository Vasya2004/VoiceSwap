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
    // MARK: - History

    func importDictationUsageFromLogIfNeeded() {
        guard !settings.didImportDictationUsageLog else { return }
        defer { settings.didImportDictationUsageLog = true }
        guard settings.dailyDictationUsage.isEmpty else { return }

        let url = Logger.shared.fileURL
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              !text.isEmpty else {
            return
        }
        let createdAt = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let imported = importedDailyDictationUsage(from: text,
                                                   fileCreatedAt: createdAt,
                                                   calendar: .current)
        guard !imported.isEmpty else { return }
        settings.dailyDictationUsage = imported
        let total = imported.reduce(0) { $0 + $1.dictationCount }
        log("usage statistics imported from local log (\(total) dictations across \(imported.count) days)")
    }

    func recordDictationUsage(text: String,
                                      audioSeconds: Double,
                                      asrSeconds: Double,
                                      at date: Date = Date()) {
        settings.dailyDictationUsage = addingDictationUsageSample(
            to: settings.dailyDictationUsage,
            at: date,
            characterCount: text.count,
            audioSeconds: audioSeconds,
            asrSeconds: asrSeconds,
            calendar: .current
        )
    }

    func addToHistory(_ text: String,
                              transcriptionDurationSeconds: Double?,
                              asrTiming: ASRTimingBreakdown? = nil,
                              rebuildMenuAfterPersisting: Bool = true) {
        guard settings.recentTranscriptLimit != .off else { return }
        let entry = TranscriptHistoryEntry(
            text: text,
            transcriptionDurationSeconds: transcriptionDurationSeconds,
            asrTiming: asrTiming,
            createdAt: Date()
        )
        let next = limitedTranscriptHistoryArchive([entry] + history)
        guard next != history else { return }
        history = next
        persistHistory()
        if rebuildMenuAfterPersisting {
            rebuildMenu()
        }
    }

    /// 60-char preview with ellipsis. Newlines collapsed so a multi-
    /// line transcript still renders as one menu row.
    func previewLine(for text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > 60 ? String(flat.prefix(60)) + "…" : flat
    }

    @objc func historyClicked(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String else { return }
        copyHistoryText(s)
    }

    /// ⌃⌥V by default: insert the newest transcript into the focused field again.
    /// Uses the same guarded insertion as a dictation; falls back to the result window.
    func pasteLastTranscript() {
        guard !isRecording, !isBusy, !isTerminating else { return }
        guard let text = history.first?.text, !text.isEmpty else {
            if settings.playFeedbackSounds { Sounds.playError() }
            log("paste last: history is empty")
            return
        }
        guard missingPermissions().isEmpty else {
            presentUninsertedResult(text, uncertain: false)
            return
        }
        let target = DictationInsertionTarget.capture()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await SafeDictationInsertion.perform(
                text,
                target: target,
                sendReturn: false,
                delayMilliseconds: self.settings.enterDelayMilliseconds,
                isCurrent: { !self.isTerminating && !self.isRecording }
            )
            if outcome != .confirmed {
                self.presentUninsertedResult(text, uncertain: outcome == .dispatched)
            }
            log("paste last: \(text.count) chars, outcome \(outcome)")
        }
    }

    func copyHistoryText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        log("history copied to clipboard (\(text.count) chars)")
    }

    @objc func clearHistoryClicked(_ sender: NSMenuItem) {
        guard !history.isEmpty else { return }
        let count = history.count
        history.removeAll()
        historyOverlayPage = 0
        persistHistory()
        log("history cleared (\(count) entries)")
        rebuildMenu()
    }

    func toggleHistoryOverlay() {
        let now = ProcessInfo.processInfo.systemUptime
        guard historyHotkeyGate.accept(at: now,
                                       minimumInterval: HISTORY_HOTKEY_DEBOUNCE_SECONDS) else {
            log("history overlay ignored duplicate hotkey trigger")
            return
        }
        if statisticsOverlayPresented {
            closeStatisticsOverlay()
            log("statistics overlay closed from hotkey")
            return
        }
        if historyOverlayPresented {
            closeHistoryOverlay()
            log("history overlay closed from hotkey")
            return
        }
        historyOverlayPage = 0
        showHistoryOverlay()
    }

    func showHistoryOverlay() {
        guard !historyOverlayPresented else {
            let panel = historyOverlayWindow ?? makeHistoryOverlayWindow()
            historyOverlayWindow = panel
            panel.contentView = makeHistoryOverlayContent()
            panel.setFrame(historyOverlayFrame(), display: true)
            panel.alphaValue = 1
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let panel = historyOverlayWindow ?? makeHistoryOverlayWindow()
        historyOverlayWindow = panel
        panel.contentView = makeHistoryOverlayContent()
        let finalFrame = historyOverlayFrame()
        historyOverlayAnimationToken += 1
        historyOverlayPresented = true
        panel.alphaValue = 1
        panel.setFrame(finalFrame, display: false)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        startHistoryOverlayDismissMonitoring()
        log("history overlay shown (page \(historyOverlayPage + 1)/\(historyOverlayPageCount), \(history.count) archived)")
    }

    func makeHistoryOverlayWindow() -> HistoryOverlayPanel {
        let panel = HistoryOverlayPanel(contentRect: historyOverlayFrame(),
                                        styleMask: [.borderless, .fullSizeContentView],
                                        backing: .buffered,
                                        defer: false)
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.closeHistoryOverlay() }
        return panel
    }

    func historyOverlayFrame() -> NSRect {
        let screen = screenForRecordingHUD()
        let visible = screen.visibleFrame
        let width: CGFloat = min(620, visible.width - 48)
        if audioFileTranscriptionState != nil {
            let height: CGFloat = 164
            return NSRect(x: visible.midX - (width / 2),
                          y: visible.midY - (height / 2),
                          width: width,
                          height: height)
        }
        let displayedHistory = historyOverlayPageEntries
        let rowHeight: CGFloat = displayedHistory.isEmpty ? 58 : CGFloat(min(displayedHistory.count, 7)) * 64
        let height: CGFloat = min(500, 42 + rowHeight)
        let y = visible.midY - (height / 2)
        return NSRect(x: visible.midX - (width / 2),
                      y: y,
                      width: width,
                      height: height)
    }

    func makeHistoryOverlayContent() -> NSView {
        historyOverlayRows.removeAll(keepingCapacity: true)
        let frame = NSRect(origin: .zero, size: historyOverlayFrame().size)
        let root = NSVisualEffectView(frame: frame)
        root.material = .underWindowBackground
        root.blendingMode = .behindWindow
        root.state = .active
        root.wantsLayer = true
        root.layer?.cornerRadius = 22
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = 1
        root.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.16).cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -12),
        ])

        let actions = NSView()
        actions.translatesAutoresizingMaskIntoConstraints = false

        let leadingActions = NSStackView()
        leadingActions.orientation = .horizontal
        leadingActions.spacing = 8
        leadingActions.alignment = .centerY
        leadingActions.translatesAutoresizingMaskIntoConstraints = false
        leadingActions.addArrangedSubview(HistoryToolbarButton(
            symbolName: "chart.xyaxis.line",
            accessibilityDescription: "Статистика",
            toolTip: "Статистика",
            target: self,
            action: #selector(showStatisticsFromHistoryOverlayClicked(_:))
        ))
        leadingActions.addArrangedSubview(HistoryToolbarButton(
            symbolName: "waveform.badge.plus",
            accessibilityDescription: "Транскрибировать аудиофайлы",
            toolTip: "Выбрать аудиофайлы для транскрибации",
            target: self,
            action: #selector(transcribeAudioFilesFromHistoryOverlayClicked(_:))
        ))

        let navigation = NSStackView()
        navigation.orientation = .horizontal
        navigation.spacing = 4
        navigation.alignment = .centerY
        navigation.translatesAutoresizingMaskIntoConstraints = false
        let previousPage = HistoryToolbarButton(
            symbolName: "chevron.left",
            accessibilityDescription: "Предыдущие транскрипции",
            toolTip: "Более новые транскрипции",
            target: self,
            action: #selector(showPreviousHistoryPageClicked(_:))
        )
        previousPage.isEnabled = historyOverlayPage > 0
        previousPage.alphaValue = previousPage.isEnabled ? 1 : 0.28
        navigation.addArrangedSubview(previousPage)
        let pageLabel = HistoryItemLabel("\(historyOverlayPage + 1) / \(historyOverlayPageCount)")
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        pageLabel.textColor = .secondaryLabelColor
        pageLabel.alignment = .center
        pageLabel.widthAnchor.constraint(equalToConstant: 42).isActive = true
        navigation.addArrangedSubview(pageLabel)
        let nextPage = HistoryToolbarButton(
            symbolName: "chevron.right",
            accessibilityDescription: "Следующие транскрипции",
            toolTip: "Более старые транскрипции",
            target: self,
            action: #selector(showNextHistoryPageClicked(_:))
        )
        nextPage.isEnabled = historyOverlayPage + 1 < historyOverlayPageCount
        nextPage.alphaValue = nextPage.isEnabled ? 1 : 0.28
        navigation.addArrangedSubview(nextPage)

        let settingsButton = HistoryToolbarButton(
            symbolName: "gearshape",
            accessibilityDescription: "Настройки",
            toolTip: "Настройки",
            target: self,
            action: #selector(showSetupFromHistoryOverlayClicked(_:))
        )
        settingsButton.translatesAutoresizingMaskIntoConstraints = false

        actions.addSubview(leadingActions)
        actions.addSubview(navigation)
        actions.addSubview(settingsButton)
        NSLayoutConstraint.activate([
            actions.heightAnchor.constraint(equalToConstant: 32),
            leadingActions.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            leadingActions.centerYAnchor.constraint(equalTo: actions.centerYAnchor),
            navigation.centerXAnchor.constraint(equalTo: actions.centerXAnchor),
            navigation.centerYAnchor.constraint(equalTo: actions.centerYAnchor),
            settingsButton.trailingAnchor.constraint(equalTo: actions.trailingAnchor),
            settingsButton.centerYAnchor.constraint(equalTo: actions.centerYAnchor),
        ])
        stack.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        if let state = audioFileTranscriptionState {
            let progress = makeAudioFileTranscriptionProgressView(state)
            stack.addArrangedSubview(progress)
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            return root
        }

        let displayedHistory = historyOverlayPageEntries
        if displayedHistory.isEmpty {
            let empty = HistoryItemLabel("No dictations yet")
            empty.font = .systemFont(ofSize: 13)
            empty.textColor = .secondaryLabelColor
            empty.alignment = .center
            stack.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        } else {
            for item in displayedHistory {
                let row = historyOverlayRow(index: item.archiveIndex, entry: item.entry)
                historyOverlayRows.append(row)
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }

        return root
    }

    func makeAudioFileTranscriptionProgressView(_ state: AudioFileTranscriptionProgressState) -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 7
        container.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 2, right: 8)

        let title = HistoryItemLabel(audioFileTranscriptionTitle(state))
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.textColor = .labelColor
        container.addArrangedSubview(title)
        title.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -16).isActive = true
        audioFileTranscriptionTitleLabel = title

        let detail = HistoryItemLabel(audioFileTranscriptionDetail(state))
        detail.font = .systemFont(ofSize: 12, weight: .medium)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingMiddle
        container.addArrangedSubview(detail)
        detail.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -16).isActive = true
        audioFileTranscriptionDetailLabel = detail

        let progress = NSProgressIndicator()
        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.doubleValue = state.overallProgress
        container.addArrangedSubview(progress)
        progress.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -16).isActive = true
        audioFileTranscriptionProgressIndicator = progress

        if !state.isRunning, !state.savedURLs.isEmpty {
            let reveal = NSButton(title: "Показать в Finder",
                                  target: self,
                                  action: #selector(revealAudioFileTranscriptionsClicked(_:)))
            reveal.bezelStyle = .rounded
            reveal.controlSize = .small
            reveal.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            reveal.imagePosition = .imageLeading
            container.addArrangedSubview(reveal)
        }
        return container
    }

    func audioFileTranscriptionTitle(_ state: AudioFileTranscriptionProgressState) -> String {
        if state.isRunning {
            return "Транскрибирую \(min(state.completedCount + 1, state.totalCount)) из \(state.totalCount)"
        }
        if state.failedFileNames.isEmpty {
            return state.savedURLs.count == 1 ? "Транскрибация готова" : "Готово: \(state.savedURLs.count) файлов"
        }
        return "Готово: \(state.savedURLs.count) · Ошибок: \(state.failedFileNames.count)"
    }

    func audioFileTranscriptionDetail(_ state: AudioFileTranscriptionProgressState) -> String {
        if state.isRunning {
            if let progress = state.currentFileProgress {
                return "\(Int((progress * 100).rounded()))% · \(state.currentFileName)"
            }
            return state.currentFileName
        }
        if let directory = state.savedURLs.first?.deletingLastPathComponent() {
            return "Сохранено в \(directory.path)"
        }
        if let failed = state.failedFileNames.first {
            return "Не удалось обработать: \(failed)"
        }
        return "Файлы не выбраны"
    }

    func refreshAudioFileTranscriptionProgressUI() {
        guard let state = audioFileTranscriptionState else { return }
        audioFileTranscriptionTitleLabel?.stringValue = audioFileTranscriptionTitle(state)
        audioFileTranscriptionDetailLabel?.stringValue = audioFileTranscriptionDetail(state)
        audioFileTranscriptionProgressIndicator?.doubleValue = state.overallProgress
    }

    func historyOverlayRow(index: Int, entry: TranscriptHistoryEntry) -> HistoryTranscriptItemView {
        HistoryTranscriptItemView(transcript: entry.text,
                                  preview: previewLine(for: entry.text),
                                  transcriptionDurationSeconds: entry.transcriptionDurationSeconds,
                                  asrTiming: entry.asrTiming,
                                  historyIndex: index,
                                  target: self,
                                  action: #selector(historyOverlayItemClicked(_:)),
                                  onDelete: { [weak self] historyIndex in
                                      self?.deleteHistoryOverlayItem(at: historyIndex)
                                  })
    }

    @objc func historyOverlayItemClicked(_ sender: HistoryTranscriptItemView) {
        copyHistoryText(sender.transcript)
        closeHistoryOverlay()
    }

    @objc func showPreviousHistoryPageClicked(_ sender: Any) {
        guard historyOverlayPage > 0 else { return }
        historyOverlayPage -= 1
        showHistoryOverlay()
    }

    @objc func showNextHistoryPageClicked(_ sender: Any) {
        guard historyOverlayPage + 1 < historyOverlayPageCount else { return }
        historyOverlayPage += 1
        showHistoryOverlay()
    }

    func deleteHistoryOverlayItem(at historyIndex: Int) {
        let next = transcriptHistoryArchive(history, removing: historyIndex)
        guard next != history else { return }
        history = next
        persistHistory()
        clampHistoryOverlayPage()
        log("history entry deleted from overlay (\(visibleHistory.count) visible, \(history.count) archived)")
        rebuildMenu()
        showHistoryOverlay()
    }

    func closeHistoryOverlay() {
        guard let panel = historyOverlayWindow, historyOverlayPresented || panel.isVisible else { return }
        historyOverlayAnimationToken += 1
        historyOverlayPresented = false
        stopHistoryOverlayDismissMonitoring()
        let token = historyOverlayAnimationToken
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.08
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel,
                      self.historyOverlayAnimationToken == token else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
                if self.audioFileTranscriptionState?.isRunning == false {
                    self.audioFileTranscriptionState = nil
                    self.audioFileTranscriptionProgressIndicator = nil
                    self.audioFileTranscriptionTitleLabel = nil
                    self.audioFileTranscriptionDetailLabel = nil
                }
            }
        }
    }

    func startHistoryOverlayDismissMonitoring() {
        stopHistoryOverlayDismissMonitoring()

        historyOverlayGlobalDismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                self?.closeHistoryOverlay()
            }
        }

        historyOverlayLocalDismissMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            let shouldConsume = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                guard let panel = self.historyOverlayWindow else { return false }
                let screenPoint = NSEvent.mouseLocation
                guard panel.frame.contains(screenPoint) else {
                    self.closeHistoryOverlay()
                    return false
                }

                let windowPoint = panel.convertPoint(fromScreen: screenPoint)
                let rows = self.historyOverlayRows
                for row in rows {
                    guard let hitAction = row.hitAction(atWindowPoint: windowPoint) else { continue }
                    switch hitAction {
                    case .copy(let transcript):
                        self.copyHistoryText(transcript)
                        DispatchQueue.main.async { [weak self] in
                            self?.closeHistoryOverlay()
                        }
                    case .delete(let historyIndex):
                        DispatchQueue.main.async { [weak self] in
                            self?.deleteHistoryOverlayItem(at: historyIndex)
                        }
                    }
                    return true
                }
                return false
            }
            return shouldConsume ? nil : event
        }
    }

    func stopHistoryOverlayDismissMonitoring() {
        if let monitor = historyOverlayGlobalDismissMonitor {
            NSEvent.removeMonitor(monitor)
            historyOverlayGlobalDismissMonitor = nil
        }
        if let monitor = historyOverlayLocalDismissMonitor {
            NSEvent.removeMonitor(monitor)
            historyOverlayLocalDismissMonitor = nil
        }
    }

    @objc func transcribeAudioFilesFromHistoryOverlayClicked(_ sender: Any) {
        guard audioFileTranscriptionTask == nil else {
            if settings.playFeedbackSounds { Sounds.playError() }
            return
        }
        guard isReady, !isRecording, !isBusy, !isTerminating else {
            flashErrorFeedback()
            return
        }

        closeHistoryOverlay()
        let panel = NSOpenPanel()
        panel.title = "Транскрибировать аудиофайлы"
        panel.message = "Выберите один или несколько аудиофайлов. Результаты сохранятся как .txt."
        panel.prompt = "Транскрибировать"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.begin { [weak self] response in
            Task { @MainActor in
                guard response == .OK, let self else { return }
                let urls = panel.urls.filter { $0.isFileURL }
                guard !urls.isEmpty else { return }
                self.startAudioFileTranscription(urls)
            }
        }
    }

    func startAudioFileTranscription(_ urls: [URL]) {
        guard audioFileTranscriptionTask == nil,
              isReady, !isRecording, !isBusy, !isTerminating,
              !urls.isEmpty else { return }

        let outputDirectory = URL(
            fileURLWithPath: settings.audioFileTranscriptionOutputDirectory,
            isDirectory: true
        ).standardizedFileURL
        audioFileTranscriptionGeneration += 1
        let generation = audioFileTranscriptionGeneration
        audioFileTranscriptionState = AudioFileTranscriptionProgressState(totalCount: urls.count)
        isBusy = true
        setMenuBarState(.busy)
        rebuildMenu()
        showHistoryOverlay()
        log("audio file transcription started (\(urls.count) files → \(outputDirectory.path))")

        audioFileTranscriptionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.createDirectory(at: outputDirectory,
                                                        withIntermediateDirectories: true)
            } catch {
                self.finishAudioFileTranscription(
                    generation: generation,
                    directoryError: error.localizedDescription
                )
                return
            }

            for (index, url) in urls.enumerated() {
                guard !Task.isCancelled,
                      self.audioFileTranscriptionGeneration == generation else { return }
                self.audioFileTranscriptionState?.currentFileName = url.lastPathComponent
                self.audioFileTranscriptionState?.currentFileProgress = nil
                self.refreshAudioFileTranscriptionProgressUI()

                do {
                    let requestedAt = ProcessInfo.processInfo.systemUptime
                    let transcription = try await self.asr.transcribe(
                        fileURL: url,
                        language: self.settings.dictationLanguage.fluidLanguage,
                        requestedAt: requestedAt,
                        progressHandler: { [weak self] progress in
                            Task { @MainActor in
                                guard let self,
                                      self.audioFileTranscriptionGeneration == generation,
                                      self.audioFileTranscriptionState?.completedCount == index else { return }
                                self.audioFileTranscriptionState?.currentFileProgress = progress
                                self.refreshAudioFileTranscriptionProgressUI()
                            }
                        }
                    )
                    let processed = processedDictationText(
                        rawTranscript: transcription.text,
                        corrections: self.settings.transcriptCorrections,
                        removeFillerWords: self.settings.removeFillerWords,
                        removeFinalPeriod: self.settings.removeFinalPeriod,
                        language: self.settings.dictationLanguage
                    ).text
                    guard !processed.isEmpty else {
                        throw NSError(
                            domain: "Molvy.AudioFileTranscription",
                            code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "Speech was not recognized."]
                        )
                    }
                    let outputURL = availableTranscriptOutputURL(for: url,
                                                                 in: outputDirectory)
                    try (processed + "\n").write(to: outputURL,
                                                   atomically: true,
                                                   encoding: .utf8)
                    self.audioFileTranscriptionState?.savedURLs.append(outputURL)
                    log("audio file transcribed: \(url.lastPathComponent) → \(outputURL.lastPathComponent)")
                } catch {
                    self.audioFileTranscriptionState?.failedFileNames.append(url.lastPathComponent)
                    log("audio file transcription failed for \(url.lastPathComponent): \(error.localizedDescription)")
                }

                self.audioFileTranscriptionState?.completedCount = index + 1
                self.audioFileTranscriptionState?.currentFileProgress = nil
                self.refreshAudioFileTranscriptionProgressUI()
            }

            self.finishAudioFileTranscription(generation: generation)
        }
    }

    func finishAudioFileTranscription(generation: Int,
                                              directoryError: String? = nil) {
        guard audioFileTranscriptionGeneration == generation else { return }
        if let directoryError {
            audioFileTranscriptionState?.failedFileNames = [directoryError]
        }
        audioFileTranscriptionState?.isRunning = false
        audioFileTranscriptionState?.currentFileProgress = nil
        audioFileTranscriptionTask = nil
        isBusy = false
        setMenuBarState(.idle)
        rebuildMenu()
        if historyOverlayPresented {
            showHistoryOverlay()
        }
        let savedCount = audioFileTranscriptionState?.savedURLs.count ?? 0
        let failedCount = audioFileTranscriptionState?.failedFileNames.count ?? 0
        if settings.playFeedbackSounds {
            savedCount > 0 ? Sounds.playDone() : Sounds.playError()
        }
        log("audio file transcription finished (\(savedCount) saved, \(failedCount) failed)")
        let didRestartAudio = runDeferredAudioRouteRefreshIfNeeded()
        if !didRestartAudio {
            scheduleAudioIdleStop(reason: "audio file transcription finished")
        }
    }

    @objc func revealAudioFileTranscriptionsClicked(_ sender: Any) {
        guard let url = audioFileTranscriptionState?.savedURLs.first else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func showStatisticsFromHistoryOverlayClicked(_ sender: Any) {
        closeHistoryOverlay()
        showStatisticsOverlay()
    }

    func showStatisticsOverlay() {
        let panel = statisticsOverlayWindow ?? makeStatisticsOverlayWindow()
        statisticsOverlayWindow = panel
        panel.contentView = makeStatisticsOverlayContent()
        let finalFrame = statisticsOverlayFrame()
        statisticsOverlayAnimationToken += 1
        statisticsOverlayPresented = true
        panel.alphaValue = 0
        panel.setFrame(finalFrame.offsetBy(dx: 0, dy: -7), display: false)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        startStatisticsOverlayDismissMonitoring()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(finalFrame, display: true)
        }
        log("statistics overlay shown")
    }

    func makeStatisticsOverlayWindow() -> HistoryOverlayPanel {
        let panel = HistoryOverlayPanel(contentRect: statisticsOverlayFrame(),
                                        styleMask: [.borderless, .fullSizeContentView],
                                        backing: .buffered,
                                        defer: false)
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.closeStatisticsOverlay() }
        return panel
    }

    func statisticsOverlayFrame() -> NSRect {
        let screen = screenForRecordingHUD()
        let visible = screen.visibleFrame
        let width = min(CGFloat(1_140), visible.width - 40)
        let height = min(CGFloat(750), visible.height - 40)
        return NSRect(x: visible.midX - (width / 2),
                      y: visible.midY - (height / 2),
                      width: width,
                      height: height)
    }

    func makeStatisticsOverlayContent() -> NSView {
        let calendar = Calendar.current
        let snapshot = lastSevenCompletedDictationUsage(
            settings.dailyDictationUsage,
            referenceDate: Date(),
            calendar: calendar
        )
        let frame = NSRect(origin: .zero, size: statisticsOverlayFrame().size)
        let root = NSVisualEffectView(frame: frame)
        root.material = .underWindowBackground
        root.blendingMode = .behindWindow
        root.state = .active
        root.wantsLayer = true
        root.layer?.cornerRadius = 26
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = 1
        root.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.16).cgColor

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(header)

        let backButton = HistoryToolbarButton(
            symbolName: "clock.arrow.circlepath",
            accessibilityDescription: "История",
            toolTip: "Вернуться к истории",
            target: self,
            action: #selector(showHistoryFromStatisticsOverlayClicked(_:))
        )
        backButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(backButton)

        let title = HistoryItemLabel("Статистика")
        title.font = .systemFont(ofSize: 28, weight: .bold)
        title.textColor = .labelColor
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)

        let subtitle = HistoryItemLabel("\(russianUsageDateRange(snapshot, calendar: calendar)) · сегодня не учитывается")
        subtitle.font = .systemFont(ofSize: 14, weight: .regular)
        subtitle.textColor = .secondaryLabelColor
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(subtitle)

        let metrics = NSStackView()
        metrics.orientation = .horizontal
        metrics.alignment = .top
        metrics.distribution = .fillEqually
        metrics.spacing = 14
        metrics.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(metrics)

        let metricCards = [
            UsageMetricCard(symbolName: "textformat",
                            tint: MolvyBrand.accentText,
                            title: "СИМВОЛЫ",
                            value: formattedUsageInteger(snapshot.totalCharacters),
                            detail: "в готовом тексте"),
            UsageMetricCard(symbolName: "waveform",
                            tint: MolvyBrand.accentText,
                            title: "ДИКТОВКИ",
                            value: formattedUsageInteger(snapshot.totalDictations),
                            detail: "завершённые записи"),
            UsageMetricCard(symbolName: "mic.fill",
                            tint: MolvyBrand.accentText,
                            title: "ВРЕМЯ РЕЧИ",
                            value: formattedUsageDuration(snapshot.totalAudioSeconds),
                            detail: "суммарно"),
            UsageMetricCard(symbolName: "bolt.fill",
                            tint: MolvyBrand.accentText,
                            title: "ТРАНСКРИПЦИЯ",
                            value: formattedUsageSeconds(snapshot.averageASRSeconds),
                            detail: "в среднем"),
        ]
        metricCards.forEach(metrics.addArrangedSubview)

        let charts = NSStackView()
        charts.orientation = .horizontal
        charts.alignment = .top
        charts.distribution = .fill
        charts.spacing = 14
        charts.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(charts)

        let chartContainer = NSView()
        chartContainer.wantsLayer = true
        chartContainer.layer?.cornerRadius = 16
        chartContainer.layer?.cornerCurve = .continuous
        chartContainer.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.25).cgColor
        chartContainer.layer?.borderWidth = 1
        chartContainer.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.12).cgColor
        chartContainer.translatesAutoresizingMaskIntoConstraints = false
        charts.addArrangedSubview(chartContainer)

        let chartTitle = HistoryItemLabel("Написанный текст")
        chartTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        chartTitle.textColor = .labelColor
        chartTitle.translatesAutoresizingMaskIntoConstraints = false
        chartContainer.addSubview(chartTitle)

        let chartUnit = HistoryItemLabel("символы")
        chartUnit.font = .systemFont(ofSize: 13, weight: .medium)
        chartUnit.textColor = .tertiaryLabelColor
        chartUnit.alignment = .right
        chartUnit.translatesAutoresizingMaskIntoConstraints = false
        chartContainer.addSubview(chartUnit)

        let chart = DictationUsageChartView(snapshot: snapshot, calendar: calendar)
        chart.translatesAutoresizingMaskIntoConstraints = false
        chartContainer.addSubview(chart)

        let speechChartContainer = NSView()
        speechChartContainer.wantsLayer = true
        speechChartContainer.layer?.cornerRadius = 16
        speechChartContainer.layer?.cornerCurve = .continuous
        speechChartContainer.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.25).cgColor
        speechChartContainer.layer?.borderWidth = 1
        speechChartContainer.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.12).cgColor
        speechChartContainer.translatesAutoresizingMaskIntoConstraints = false
        charts.addArrangedSubview(speechChartContainer)

        let speechChartTitle = HistoryItemLabel("Время речи")
        speechChartTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        speechChartTitle.textColor = .labelColor
        speechChartTitle.translatesAutoresizingMaskIntoConstraints = false
        speechChartContainer.addSubview(speechChartTitle)

        let speechChartUnit = HistoryItemLabel("минуты")
        speechChartUnit.font = .systemFont(ofSize: 13, weight: .medium)
        speechChartUnit.textColor = .tertiaryLabelColor
        speechChartUnit.alignment = .right
        speechChartUnit.translatesAutoresizingMaskIntoConstraints = false
        speechChartContainer.addSubview(speechChartUnit)

        let speechChart = DictationSpeechTimeChartView(snapshot: snapshot, calendar: calendar)
        speechChart.translatesAutoresizingMaskIntoConstraints = false
        speechChartContainer.addSubview(speechChart)

        let footerIcon = NSImageView()
        footerIcon.image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent",
                                   accessibilityDescription: "Эффективность")?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        footerIcon.image?.isTemplate = true
        footerIcon.contentTintColor = MolvyBrand.success
        footerIcon.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footerIcon)

        let footerText: String
        if snapshot.totalDictations > 0 {
            footerText = "В среднем \(formattedUsageInteger(Int(snapshot.averageCharactersPerDictation.rounded()))) символов за диктовку · обработка в \(String(format: "%.1f", snapshot.realtimeSpeedRatio).replacingOccurrences(of: ".", with: ","))× быстрее длительности речи"
        } else {
            footerText = "Статистика начнёт заполняться после завершённых диктовок"
        }
        let footer = HistoryItemLabel(footerText)
        footer.font = .systemFont(ofSize: 14, weight: .medium)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        footer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footer)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            header.heightAnchor.constraint(equalToConstant: 60),
            backButton.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 14),
            title.topAnchor.constraint(equalTo: header.topAnchor),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor),

            metrics.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            metrics.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            metrics.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 18),
            metrics.heightAnchor.constraint(equalToConstant: 136),

            charts.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            charts.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            charts.topAnchor.constraint(equalTo: metrics.bottomAnchor, constant: 18),
            charts.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -17),
            chartContainer.heightAnchor.constraint(equalTo: charts.heightAnchor),
            speechChartContainer.heightAnchor.constraint(equalTo: charts.heightAnchor),
            chartContainer.widthAnchor.constraint(equalTo: speechChartContainer.widthAnchor, multiplier: 1.48),

            chartTitle.leadingAnchor.constraint(equalTo: chartContainer.leadingAnchor, constant: 20),
            chartTitle.topAnchor.constraint(equalTo: chartContainer.topAnchor, constant: 18),
            chartUnit.trailingAnchor.constraint(equalTo: chartContainer.trailingAnchor, constant: -20),
            chartUnit.centerYAnchor.constraint(equalTo: chartTitle.centerYAnchor),
            chart.leadingAnchor.constraint(equalTo: chartContainer.leadingAnchor),
            chart.trailingAnchor.constraint(equalTo: chartContainer.trailingAnchor),
            chart.topAnchor.constraint(equalTo: chartTitle.bottomAnchor, constant: 8),
            chart.bottomAnchor.constraint(equalTo: chartContainer.bottomAnchor, constant: -8),

            speechChartTitle.leadingAnchor.constraint(equalTo: speechChartContainer.leadingAnchor, constant: 20),
            speechChartTitle.topAnchor.constraint(equalTo: speechChartContainer.topAnchor, constant: 18),
            speechChartUnit.trailingAnchor.constraint(equalTo: speechChartContainer.trailingAnchor, constant: -20),
            speechChartUnit.centerYAnchor.constraint(equalTo: speechChartTitle.centerYAnchor),
            speechChart.leadingAnchor.constraint(equalTo: speechChartContainer.leadingAnchor),
            speechChart.trailingAnchor.constraint(equalTo: speechChartContainer.trailingAnchor),
            speechChart.topAnchor.constraint(equalTo: speechChartTitle.bottomAnchor, constant: 8),
            speechChart.bottomAnchor.constraint(equalTo: speechChartContainer.bottomAnchor, constant: -8),

            footerIcon.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            footerIcon.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -25),
            footerIcon.widthAnchor.constraint(equalToConstant: 18),
            footerIcon.heightAnchor.constraint(equalToConstant: 18),
            footer.leadingAnchor.constraint(equalTo: footerIcon.trailingAnchor, constant: 10),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -26),
            footer.centerYAnchor.constraint(equalTo: footerIcon.centerYAnchor),
        ])
        return root
    }

    @objc func showHistoryFromStatisticsOverlayClicked(_ sender: Any) {
        closeStatisticsOverlay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.showHistoryOverlay()
        }
    }

    func closeStatisticsOverlay() {
        guard let panel = statisticsOverlayWindow,
              statisticsOverlayPresented || panel.isVisible else { return }
        statisticsOverlayAnimationToken += 1
        statisticsOverlayPresented = false
        stopStatisticsOverlayDismissMonitoring()
        let token = statisticsOverlayAnimationToken
        let finalFrame = statisticsOverlayFrame().offsetBy(dx: 0, dy: -5)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(finalFrame, display: true)
        } completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel,
                      self.statisticsOverlayAnimationToken == token else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
            }
        }
    }

    func startStatisticsOverlayDismissMonitoring() {
        stopStatisticsOverlayDismissMonitoring()
        statisticsOverlayGlobalDismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in self?.closeStatisticsOverlay() }
        }
        statisticsOverlayLocalDismissMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            let eventWindowNumber = event.windowNumber
            Task { @MainActor in
                guard let self,
                      self.statisticsOverlayWindow?.windowNumber != eventWindowNumber else { return }
                self.closeStatisticsOverlay()
            }
            return event
        }
    }

    func stopStatisticsOverlayDismissMonitoring() {
        if let monitor = statisticsOverlayGlobalDismissMonitor {
            NSEvent.removeMonitor(monitor)
            statisticsOverlayGlobalDismissMonitor = nil
        }
        if let monitor = statisticsOverlayLocalDismissMonitor {
            NSEvent.removeMonitor(monitor)
            statisticsOverlayLocalDismissMonitor = nil
        }
    }

    @objc func showSetupFromHistoryOverlayClicked(_ sender: Any) {
        closeHistoryOverlay()
        openControlPanelFromAgent()
    }

    @objc func quitClicked(_ sender: NSMenuItem) {
        guard confirmStopDictation() else { return }
        NSApp.terminate(self)
    }

    func confirmStopDictation() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Остановить Molvy?", "Stop Molvy?")
        alert.informativeText = L("Сочетание \(hotkey.hotkey.name) перестанет работать, пока вы снова не откроете Molvy. Чтобы просто скрыть окна, закройте их — диктовка продолжит работать.", "The \(hotkey.hotkey.name) dictation shortcut will stop until you open Molvy again. Use Close to hide windows while keeping dictation running.")
        alert.addButton(withTitle: L("Продолжить работу", "Keep Running"))
        alert.addButton(withTitle: L("Остановить диктовку", "Stop Dictation"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc func cancelRecordingClicked(_ sender: NSMenuItem) {
        cancelActiveRecording(reason: "menu")
    }

    @objc func copyDiagnosticsClicked(_ sender: NSMenuItem) {
        copyDiagnosticsToClipboard()
    }

    func copyDiagnosticsToClipboard() {
        let text = diagnosticsText()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        log("diagnostics copied to clipboard")
    }

    @objc func saveDiagnosticsClicked(_ sender: NSMenuItem) {
        showAppForModal()
        let panel = NSSavePanel()
        panel.title = "Save Diagnostics"
        panel.message = "Save a privacy-safe diagnostics report for a GitHub issue."
        panel.prompt = "Save"
        panel.nameFieldStringValue = "Molvy Diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try diagnosticsText().write(to: url, atomically: true, encoding: .utf8)
            log("diagnostics saved to \(privacySafeLogPath(url))")
        } catch {
            showDiagnosticsSaveError(error)
        }
    }

    func showDiagnosticsSaveError(_ error: Error) {
        log("diagnostics save failed: \(error.localizedDescription)")
        showAppForModal()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Не удалось сохранить диагностику", "Diagnostics couldn't be saved")
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: L("ОК", "OK"))
        alert.runModal()
    }
}
