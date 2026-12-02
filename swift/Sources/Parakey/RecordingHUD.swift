import Foundation
import AppKit
import AVFoundation
import ApplicationServices
import CryptoKit
import FluidAudio
import VoiceSwapCore
import UniformTypeIdentifiers

final class RecordingHUDView: NSView {
    var interfaceLanguage: InterfaceLanguage = .russian {
        didSet { if oldValue != interfaceLanguage { needsLayout = true } }
    }
    var onCancel: (() -> Void)?
    var onFinish: (() -> Void)?
    private lazy var cancelButton = hudButton("xmark", label: "Отменить диктовку", action: #selector(cancelClicked))
    private lazy var finishButton = hudButton("checkmark", label: "Завершить диктовку", action: #selector(finishClicked))

    private func hudButton(_ symbol: String, label: String, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!,
                              target: self, action: action)
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.backgroundColor = (symbol == "checkmark" ? NSColor.white : NSColor.darkGray).cgColor
        button.contentTintColor = symbol == "checkmark" ? .black : .white
        button.setAccessibilityLabel(label)
        button.toolTip = label
        addSubview(button)
        return button
    }
    @objc private func cancelClicked() { onCancel?() }
    @objc private func finishClicked() { onFinish?() }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Кнопка остановки в стиле «Слушаю…» рисуется кодом, поэтому клик ловим здесь.
    override func mouseDown(with event: NSEvent) {
        if animationStyle == .listening, mode == .recording, revealProgress >= 0.95 {
            let point = convert(event.locationInWindow, from: nil)
            if listeningStopRect.insetBy(dx: -8, dy: -8).contains(point) {
                onFinish?()
                return
            }
        }
        super.mouseDown(with: event)
    }
    override func layout() {
        super.layout()
        cancelButton.toolTip = localizedText("Отменить диктовку", "Cancel dictation", language: interfaceLanguage)
        finishButton.toolTip = localizedText("Завершить диктовку", "Finish dictation", language: interfaceLanguage)
        cancelButton.setAccessibilityLabel(cancelButton.toolTip)
        finishButton.setAccessibilityLabel(finishButton.toolTip)
        let diameter = 20 * visualScale
        let inset = 10 * visualScale
        cancelButton.frame = NSRect(x: inset, y: bounds.midY - diameter / 2, width: diameter, height: diameter)
        finishButton.frame = NSRect(x: bounds.width - inset - diameter, y: bounds.midY - diameter / 2, width: diameter, height: diameter)
        for button in [cancelButton, finishButton] {
            button.layer?.cornerRadius = diameter / 2
            let opacity = smootherstep(0.45, 0.95, revealProgress)
            button.alphaValue = opacity
            button.isHidden = opacity <= 0.001 || mode != .recording || animationStyle != .bars
            button.isEnabled = revealProgress >= 0.95 && mode == .recording
        }
    }

    var visualScale: CGFloat = RecordingHUDSize.standard.visualScale {
        didSet {
            if oldValue != visualScale { needsDisplay = true }
        }
    }

    var recordingColor: NSColor = .systemRed {
        didSet {
            if !oldValue.isEqual(recordingColor) { needsDisplay = true }
        }
    }

    var transcribingColor: NSColor = NSColor(calibratedRed: 0.0, green: 0.44, blue: 1.0, alpha: 1) {
        didSet {
            if !oldValue.isEqual(transcribingColor) { needsDisplay = true }
        }
    }

    var backgroundStyle: RecordingHUDBackgroundStyle = .system {
        didSet {
            if oldValue != backgroundStyle { needsDisplay = true }
        }
    }

    /// Стиль анимации индикатора во время записи.
    var animationStyle: RecordingHUDAnimationStyle = .bars {
        didSet {
            if oldValue != animationStyle { needsDisplay = true }
        }
    }

    var showsCapsuleStroke = true {
        didSet {
            if oldValue != showsCapsuleStroke { needsDisplay = true }
        }
    }

    var transcribingElapsedOverride: CGFloat? {
        didSet { needsDisplay = true }
    }

    var revealProgress: CGFloat = 1 {
        didSet {
            if oldValue != revealProgress { needsDisplay = true; needsLayout = true }
        }
    }

    var mode: RecordingHUDMode = .recording {
        didSet {
            if oldValue != mode {
                modeChangedAt = ProcessInfo.processInfo.systemUptime
                needsLayout = true
                needsDisplay = true
            }
        }
    }
    private var modeChangedAt = ProcessInfo.processInfo.systemUptime
    /// Область кнопки остановки (стиль «Слушаю…»), для обработки клика.
    fileprivate var listeningStopRect: NSRect = .zero
    fileprivate var micImageCache: (key: String, image: NSImage)?

    var level: Float = 0 {
        didSet {
            if oldValue != level { needsDisplay = true }
        }
    }

    var phase: CGFloat = 0 {
        didSet {
            if oldValue != phase { needsDisplay = true }
        }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        switch animationStyle {
        case .bars: drawFloatingWaveformOnly()
        case .glow: drawGlowWave()
        case .listening: drawListeningBar()
        }
    }

    private func drawFloatingWaveformOnly() {
        let reveal = max(0, min(1, revealProgress))
        // Неактивный индикатор не рисуется: плашки на экране нет.
        if reveal <= 0.001 { return }

        let clamped = CGFloat(max(0, min(1, level)))
        let audio = pow(clamped, 0.82)
        // Monotonic morph: the outer shape never overshoots or follows audio levels.
        let grow = smootherstep(0, 1, reveal)
        let contentAlpha = smootherstep(0.35, 0.95, reveal)
        let visualScale = self.visualScale
        let startDiameter: CGFloat = 6 * visualScale
        let startWidth: CGFloat = 40 * visualScale
        let finalRect = bounds.insetBy(dx: 4 * visualScale, dy: 4 * visualScale)
        let capsuleWidth = startWidth + (finalRect.width - startWidth) * grow
        let capsuleHeight = startDiameter + (finalRect.height - startDiameter) * grow
        let capsuleRect = NSRect(x: bounds.midX - (capsuleWidth / 2),
                                 y: bounds.midY - (capsuleHeight / 2),
                                 width: capsuleWidth,
                                 height: capsuleHeight)
        let capsule = NSBezierPath(roundedRect: capsuleRect,
                                   xRadius: capsuleRect.height / 2,
                                   yRadius: capsuleRect.height / 2)
        let palette = backgroundPalette(alpha: 1)
        let idleFill = NSColor(calibratedWhite: 0.5, alpha: 0.8)
        (idleFill.blended(withFraction: grow, of: palette.fill) ?? palette.fill).setFill()
        capsule.fill()
        let accent: NSColor
        switch mode {
        case .success:      accent = .systemGreen
        case .transcribing: accent = transcribingColor
        case .error:        accent = .systemYellow
        case .recording:    accent = recordingColor
        }
        let vividAccent = accent
        if showsCapsuleStroke {
            palette.stroke.withAlphaComponent(palette.stroke.alphaComponent * grow).setStroke()
            capsule.lineWidth = 1 * visualScale
            capsule.stroke()
        }

        guard contentAlpha > 0.001 else { return }

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext.current?.cgContext else {
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        capsule.addClip()
        context.setAlpha(contentAlpha)
        defer { NSGraphicsContext.restoreGraphicsState() }

        if mode == .transcribing {
            drawTranscribingWave(in: capsuleRect, alpha: 1)
            return
        }

        if mode == .success {
            drawSuccessIndicator(in: capsuleRect)
            return
        }

        if mode == .error {
            drawErrorIndicator(in: capsuleRect)
            return
        }

        let barCount = 8
        let barWidth: CGFloat = 2.05 * visualScale
        let barGap: CGFloat = 2.55 * visualScale
        let minHeight: CGFloat = 3.0 * visualScale
        let maxHeight = min(capsuleRect.height * 0.58, 13.2 * visualScale)
        let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barGap
        let startX = bounds.midX - (totalWidth / 2)
        let centerY = bounds.midY
        let centerIndex = CGFloat(barCount - 1) / 2
        let centerDenominator = max(centerIndex, 1)

        for index in 0..<barCount {
            let i = CGFloat(index)
            let normalized = (i - centerIndex) / centerDenominator
            let envelope = pow(max(0, cos(normalized * .pi / 2)), 0.62)
            let traveling = (sin((phase * 1.02) - (normalized * 2.85)) + 1) / 2
            let counter = (sin((phase * 1.57) + (i * 1.17)) + 1) / 2
            let slowVariance = (sin((phase * 0.23) + (i * 2.11)) + 1) / 2
            let perBarGain = 0.72 + (0.28 * slowVariance)
            let idleMotion = 0.14 + (0.075 * traveling) + (0.055 * counter * envelope)
            let centerBias = 0.22 + (0.78 * envelope)
            let voiceMotion = audio
                * centerBias
                * (0.18 + (0.42 * traveling) + (0.14 * counter))
                * perBarGain
            let activity = min(0.88, idleMotion + voiceMotion)
            let height = minHeight + ((maxHeight - minHeight) * activity)
            let x = startX + CGFloat(index) * (barWidth + barGap)
            let rect = NSRect(x: x,
                              y: centerY - (height / 2),
                              width: barWidth,
                              height: height)
            let path = NSBezierPath(roundedRect: rect,
                                    xRadius: barWidth / 2,
                                    yRadius: barWidth / 2)

            let glowRect = rect.insetBy(dx: -1.1 * visualScale,
                                        dy: -1.1 * visualScale)
            vividAccent.withAlphaComponent(0.07 + (0.10 * activity)).setFill()
            NSBezierPath(roundedRect: glowRect,
                         xRadius: glowRect.width / 2,
                         yRadius: glowRect.width / 2).fill()
            vividAccent.withAlphaComponent(0.74 + (0.26 * activity)).setFill()
            path.fill()
        }
    }

    private func drawTranscribingWave(in capsuleRect: NSRect, alpha: CGFloat) {
        guard alpha > 0.001 else { return }
        let recordingAccent = recordingColor
        let transcribingAccent = transcribingColor
        let barCount = 8
        let visualScale = self.visualScale
        let barWidth: CGFloat = 2.05 * visualScale
        let barGap: CGFloat = 2.55 * visualScale
        let minHeight: CGFloat = 3.2 * visualScale
        let maxHeight = min(capsuleRect.height * 0.60, 14.6 * visualScale)
        let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barGap
        let startX = capsuleRect.midX - (totalWidth / 2)
        let centerY = capsuleRect.midY
        let centerIndex = CGFloat(barCount - 1) / 2
        let centerDenominator = max(centerIndex, 1)
        let age = transcribingElapsedOverride
            ?? CGFloat(max(0, ProcessInfo.processInfo.systemUptime - modeChangedAt))
        let resolveDuration = CGFloat(RECORDING_HUD_TRANSCRIBING_RESOLVE_SECONDS)
        let resolveProgress = min(1, age / resolveDuration)
        let loopPhase = max(0, age - resolveDuration)

        for index in 0..<barCount {
            let i = CGFloat(index)
            let normalized = (i - centerIndex) / centerDenominator
            let envelope = pow(max(0, cos(normalized * .pi / 2)), 0.62)
            let barProgress = CGFloat(index) / CGFloat(max(1, barCount - 1))
            let conversion = smoothstep(barProgress - 0.34, barProgress + 0.08, resolveProgress)
            let front = max(0, 1 - abs(resolveProgress - barProgress) / 0.18) * (1 - smoothstep(0.82, 1, resolveProgress))
            let reverseHead = 1 - (loopPhase * 3.8).truncatingRemainder(dividingBy: 1)
            let reversePulse = max(0, 1 - abs(reverseHead - barProgress) / 0.24)
            let loopWave = (sin((loopPhase * 6.2) + (i * 0.56)) + 1) / 2
            let loopCounter = (sin((loopPhase * 2.8) + (i * 1.27)) + 1) / 2
            let resolveLift = front * (0.48 + (0.30 * envelope))
            let blueLoop = conversion * ((0.14 * loopWave) + (0.08 * loopCounter * envelope) + (0.34 * reversePulse))
            let redHold = (1 - conversion) * (0.16 + (0.12 * envelope))
            let activity = min(0.94,
                               0.15
                               + (0.24 * envelope)
                               + redHold
                               + blueLoop
                               + resolveLift)
            let height = minHeight + ((maxHeight - minHeight) * activity)
            let x = startX + CGFloat(index) * (barWidth + barGap)
            let rect = NSRect(x: x,
                              y: centerY - (height / 2),
                              width: barWidth,
                              height: height)
            let path = NSBezierPath(roundedRect: rect,
                                    xRadius: barWidth / 2,
                                    yRadius: barWidth / 2)

            let glowRect = rect.insetBy(dx: -1.35 * visualScale,
                                        dy: -1.45 * visualScale)
            let fillColor = recordingAccent.blended(withFraction: conversion, of: transcribingAccent) ?? transcribingAccent
            let glowAlpha = (0.055 + (0.12 * front) + (0.10 * reversePulse) + (0.045 * conversion)) * alpha
            fillColor.withAlphaComponent(glowAlpha).setFill()
            NSBezierPath(roundedRect: glowRect,
                         xRadius: glowRect.width / 2,
                         yRadius: glowRect.width / 2).fill()
            fillColor.withAlphaComponent((0.58 + (0.26 * front) + (0.20 * reversePulse) + (0.14 * conversion)) * alpha).setFill()
            path.fill()
        }
    }

    private func drawSuccessIndicator(in rect: NSRect) {
        let path = NSBezierPath()
        path.lineWidth = 2.2 * visualScale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: NSPoint(x: rect.midX - 6 * visualScale, y: rect.midY))
        path.line(to: NSPoint(x: rect.midX - 2 * visualScale, y: rect.midY + 4 * visualScale))
        path.line(to: NSPoint(x: rect.midX + 7 * visualScale, y: rect.midY - 5 * visualScale))
        NSColor.systemGreen.setStroke()
        path.stroke()
    }

    /// Static exclamation mark drawn inside the yellow error capsule.
    private func drawErrorIndicator(in capsuleRect: NSRect) {
        let visualScale = self.visualScale
        let accent = NSColor.systemYellow
        let stemWidth: CGFloat = 2.4 * visualScale
        let stemHeight: CGFloat = min(capsuleRect.height * 0.38, 9 * visualScale)
        let dotDiameter: CGFloat = 2.4 * visualScale
        let gap: CGFloat = 2.0 * visualScale
        let totalHeight = stemHeight + gap + dotDiameter
        let topY = capsuleRect.midY + (totalHeight / 2)

        let stemRect = NSRect(x: capsuleRect.midX - (stemWidth / 2),
                              y: topY - stemHeight,
                              width: stemWidth,
                              height: stemHeight)
        accent.withAlphaComponent(0.88).setFill()
        NSBezierPath(roundedRect: stemRect,
                     xRadius: stemWidth / 2,
                     yRadius: stemWidth / 2).fill()

        let dotRect = NSRect(x: capsuleRect.midX - (dotDiameter / 2),
                             y: topY - totalHeight,
                             width: dotDiameter,
                             height: dotDiameter)
        NSBezierPath(ovalIn: dotRect).fill()
    }

    private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ value: CGFloat) -> CGFloat {
        guard edge0 != edge1 else { return value >= edge1 ? 1 : 0 }
        let t = max(0, min(1, (value - edge0) / (edge1 - edge0)))
        return t * t * (3 - (2 * t))
    }

    private func smootherstep(_ edge0: CGFloat, _ edge1: CGFloat, _ value: CGFloat) -> CGFloat {
        guard edge0 != edge1 else { return value >= edge1 ? 1 : 0 }
        return CGFloat(HUDMotion.progress(Double((value - edge0) / (edge1 - edge0))))
    }

    private func backgroundPalette(alpha: CGFloat) -> (fill: NSColor, stroke: NSColor) {
        let light = shouldUseLightBackground()
        if light {
            return (
                NSColor(calibratedWhite: 1.0, alpha: 0.84 * alpha),
                NSColor(calibratedWhite: 0.0, alpha: 0.14 * alpha)
            )
        }
        return (
            NSColor(calibratedWhite: 0.0, alpha: 0.96 * alpha),
            NSColor(calibratedWhite: 0.22, alpha: 0.26 * alpha)
        )
    }

    private func shouldUseLightBackground() -> Bool {
        switch backgroundStyle {
        case .light:
            return true
        case .dark:
            return false
        case .system:
            let appearance = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            return appearance == .aqua
        }
    }

}

let RECORDING_HUD_EXPORT_ARGUMENT = "--export-hud-animation"

@MainActor
func exportRecordingHUDAnimationFrames(to directory: URL) throws {
    let fileManager = FileManager.default
    if fileManager.fileExists(atPath: directory.path) {
        try fileManager.removeItem(at: directory)
    }
    try fileManager.createDirectory(at: directory,
                                    withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])

    let hudSize = Settings.shared.recordingHUDSize
    let pointSize = hudSize.expandedSize
    let pixelScale: CGFloat = 4
    let pixelWidth = Int((pointSize.width * pixelScale).rounded())
    let pixelHeight = Int((pointSize.height * pixelScale).rounded())
    let framesPerSecond = 120.0
    let emptyLead = 0.35
    let recordingDuration = 6.20
    let transcribingDuration = 2.40
    let emptyTail = 0.50
    let totalDuration = emptyLead
        + RECORDING_HUD_ANIMATE_IN_SECONDS
        + recordingDuration
        + transcribingDuration
        + RECORDING_HUD_ANIMATE_OUT_SECONDS
        + emptyTail
    let frameCount = Int((totalDuration * framesPerSecond).rounded())

    let view = RecordingHUDView(frame: NSRect(origin: .zero, size: pointSize))
    view.visualScale = hudSize.visualScale
    view.recordingColor = .white
    view.transcribingColor = .white
    view.backgroundStyle = .dark
    view.showsCapsuleStroke = false
    view.mode = .recording

    var phase: CGFloat = 0
    for frameIndex in 0..<frameCount {
        try autoreleasepool {
            let time = Double(frameIndex) / framesPerSecond
            let revealStart = emptyLead
            let recordingStart = revealStart + RECORDING_HUD_ANIMATE_IN_SECONDS
            let transcribingStart = recordingStart + recordingDuration
            let hideStart = transcribingStart + transcribingDuration
            let tailStart = hideStart + RECORDING_HUD_ANIMATE_OUT_SECONDS

            let reveal: CGFloat
            let level: Float
            let mode: RecordingHUDMode
            let transcribingElapsed: CGFloat?
            if time < revealStart {
                reveal = 0
                level = 0
                mode = .recording
                transcribingElapsed = nil
            } else if time < recordingStart {
                reveal = CGFloat((time - revealStart) / RECORDING_HUD_ANIMATE_IN_SECONDS)
                level = 0
                mode = .recording
                transcribingElapsed = nil
            } else if time < transcribingStart {
                reveal = 1
                let voiceTime = time - recordingStart
                let syllables = pow(max(0, sin((voiceTime * 8.7) + 0.35)), 0.58)
                let phrasing = 0.58 + (0.42 * ((sin((voiceTime * 2.15) - 0.7) + 1) / 2))
                let detail = 0.78 + (0.22 * ((sin((voiceTime * 13.4) + 1.8) + 1) / 2))
                level = Float(min(0.94, 0.10 + (0.78 * syllables * phrasing * detail)))
                mode = .recording
                transcribingElapsed = nil
            } else if time < hideStart {
                reveal = 1
                level = 0
                mode = .transcribing
                transcribingElapsed = CGFloat(time - transcribingStart)
            } else if time < tailStart {
                reveal = 1 - CGFloat((time - hideStart) / RECORDING_HUD_ANIMATE_OUT_SECONDS)
                level = 0
                mode = .transcribing
                transcribingElapsed = CGFloat(time - transcribingStart)
            } else {
                reveal = 0
                level = 0
                mode = .transcribing
                transcribingElapsed = CGFloat(time - transcribingStart)
            }

            phase += recordingHUDPhaseSpeed(mode: mode, level: level)
                / CGFloat(framesPerSecond)
            view.revealProgress = max(0, min(1, reveal))
            view.mode = mode
            view.transcribingElapsedOverride = transcribingElapsed
            view.level = level
            view.phase = phase

            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                                pixelsWide: pixelWidth,
                                                pixelsHigh: pixelHeight,
                                                bitsPerSample: 8,
                                                samplesPerPixel: 4,
                                                hasAlpha: true,
                                                isPlanar: false,
                                                colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0,
                                                bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
                throw NSError(domain: "SuperDictateHUDExport", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Could not create an RGBA frame."])
            }
            bitmap.size = pointSize
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.clear(NSRect(origin: .zero, size: pointSize))
            context.cgContext.scaleBy(x: pixelScale, y: pixelScale)
            view.displayIgnoringOpacity(view.bounds, in: context)
            context.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()

            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw NSError(domain: "SuperDictateHUDExport", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "Could not encode a PNG frame."])
            }
            let name = String(format: "frame-%05d.png", frameIndex)
            try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
    }

    print("HUD_EXPORT frames=\(frameCount) fps=120 size=\(pixelWidth)x\(pixelHeight) duration=\(String(format: "%.3f", totalDuration))")
}


// MARK: - Стили «Свечение» и «Слушаю…»

extension RecordingHUDView {
    /// Фаза анимации с учётом системной настройки «Уменьшить движение».
    private var effectivePhase: CGFloat {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : phase
    }

    /// Время в режиме распознавания (для плавных бегущих эффектов).
    private var modeAge: CGFloat {
        transcribingElapsedOverride
            ?? CGFloat(max(0, ProcessInfo.processInfo.systemUptime - modeChangedAt))
    }

    /// Общее появление/исчезновение: прозрачность и лёгкое масштабирование от центра.
    private func withRevealTransform(_ body: () -> Void) {
        let reveal = max(0, min(1, revealProgress))
        guard reveal > 0.001, let context = NSGraphicsContext.current?.cgContext else { return }
        let alpha = smootherstep(0, 0.9, reveal)
        let scale = 0.9 + 0.1 * smootherstep(0, 1, reveal)
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        context.setAlpha(alpha)
        body()
        context.restoreGState()
    }

    // MARK: Свечение

    /// Светящиеся переплетающиеся волны без плашки; амплитуда следует за громкостью голоса.
    fileprivate func drawGlowWave() {
        withRevealTransform {
            let unit = visualScale / 1.5
            let rect = bounds
            let isError = mode == .error
            let isTranscribing = mode == .transcribing

            let pillRect = rect.insetBy(dx: 3 * unit, dy: 4 * unit)
            let pill = NSBezierPath(roundedRect: pillRect, xRadius: 14 * unit, yRadius: 14 * unit)
            NSColor(calibratedWhite: 0.07, alpha: 0.96).setFill()
            pill.fill()
            NSColor.white.withAlphaComponent(0.12).setStroke()
            pill.lineWidth = unit
            pill.stroke()
            pill.addClip()

            let time = effectivePhase * 0.16
            let audio = pow(CGFloat(max(0, min(1, level))), 0.7)
            let drive: CGFloat
            if isTranscribing {
                drive = 0.30 + 0.10 * sin(modeAge * 4.2)
            } else if isError {
                drive = 0
            } else {
                drive = 0.14 + 0.86 * min(1, audio * 1.25)
            }

            let width = rect.width * 0.88
            let startX = rect.midX - width / 2
            let amplitude = rect.height * 0.38 * drive
            let steps = 72
            let ribbons: [(freq: CGFloat, speed: CGFloat, gain: CGFloat)] = [
                (1.55, 1.0, 1.0), (2.25, -1.35, 0.72), (3.05, 0.8, 0.46),
            ]
            // Слои обводки: от широкого красного ореола до тонкого белого ядра.
            let layers: [(width: CGFloat, color: NSColor)] = mode == .success
                ? [(18, NSColor.systemGreen.withAlphaComponent(0.12)), (6, NSColor.systemGreen.withAlphaComponent(0.55)), (2, NSColor.systemGreen.withAlphaComponent(1))]
                : isError
                ? [(8, NSColor.systemYellow.withAlphaComponent(0.10)), (3, NSColor.systemYellow.withAlphaComponent(0.9))]
                : [(22, NSColor(calibratedRed: 0.90, green: 0.12, blue: 0.06, alpha: 0.05)),
                   (10, NSColor(calibratedRed: 0.95, green: 0.18, blue: 0.08, alpha: 0.08)),
                   (5, NSColor(calibratedRed: 1.00, green: 0.42, blue: 0.14, alpha: 0.20)),
                   (2.2, NSColor(calibratedRed: 1.00, green: 0.70, blue: 0.40, alpha: 0.55)),
                   (0.9, NSColor(calibratedRed: 1.00, green: 0.97, blue: 0.90, alpha: 0.96))]

            NSGraphicsContext.current?.compositingOperation = .plusLighter
            for (index, ribbon) in ribbons.enumerated() {
                let path = NSBezierPath()
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                for step in 0...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    let envelope = pow(sin(t * .pi), 1.3)
                    let wave = sin(t * 2 * .pi * ribbon.freq + time * ribbon.speed * 2 * .pi)
                        + 0.35 * sin(t * 2 * .pi * ribbon.freq * 2.1 - time * ribbon.speed * 3.1 + CGFloat(index))
                    let point = NSPoint(x: startX + width * t,
                                        y: rect.midY + wave * amplitude * ribbon.gain * envelope * 0.74)
                    if step == 0 { path.move(to: point) } else { path.line(to: point) }
                }
                for layer in layers {
                    path.lineWidth = layer.width * unit * (index == 0 ? 1 : 0.85)
                    layer.color.setStroke()
                    path.stroke()
                }
            }
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        }
    }

    // MARK: Строка «Слушаю…»

    private func tintedMic(pointSize: CGFloat, color: NSColor) -> NSImage? {
        let key = "\(pointSize)"
        if let cached = micImageCache, cached.key == key { return cached.image }
        guard let symbol = NSImage(systemSymbolName: "mic", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: .regular)) else { return nil }
        let tinted = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            color.set()
            rect.fill(using: .sourceIn)
            return true
        }
        micImageCache = (key, tinted)
        return tinted
    }

    /// Капсула «Слушаю…»: подпись, микрофон, эквалайзер из точек 3×9 и кнопка остановки.
    fileprivate func drawListeningBar() {
        withRevealTransform {
            let unit = visualScale / 1.5
            let rect = bounds.insetBy(dx: 2 * unit, dy: 2 * unit)
            let isError = mode == .error
            let accent = mode == .success ? NSColor.systemGreen : isError
                ? NSColor.systemYellow
                : NSColor(calibratedRed: 1.0, green: 0.76, blue: 0.48, alpha: 1)

            let pill = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
            NSColor(calibratedRed: 0.36, green: 0.26, blue: 0.21, alpha: 0.96).setFill()
            pill.fill()
            NSColor(calibratedWhite: 1, alpha: 0.08).setStroke()
            pill.lineWidth = 1 * unit
            pill.stroke()

            // Подпись слева.
            let title: String
            switch mode {
            case .recording: title = localizedText("Слушаю…", "Listening…", language: interfaceLanguage)
            case .transcribing: title = localizedText("Расшифровываю…", "Transcribing…", language: interfaceLanguage)
            case .error: title = localizedText("Ошибка", "Error", language: interfaceLanguage)
            case .success: title = localizedText("Готово", "Done", language: interfaceLanguage)
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14 * unit, weight: .regular),
                .foregroundColor: NSColor.white,
            ]
            let titleSize = (title as NSString).size(withAttributes: attributes)
            (title as NSString).draw(at: NSPoint(x: rect.minX + 20 * unit, y: rect.midY - titleSize.height / 2),
                                     withAttributes: attributes)

            // Кнопка остановки справа.
            let side = 13 * unit
            let stopRect = NSRect(x: rect.maxX - 18 * unit - side, y: rect.midY - side / 2, width: side, height: side)
            if mode == .recording {
                accent.setFill()
                NSBezierPath(roundedRect: stopRect, xRadius: 3 * unit, yRadius: 3 * unit).fill()
            }
            listeningStopRect = mode == .recording ? stopRect : .zero

            // Эквалайзер из точек.
            let columns = 9, rows = 3
            let diameter = 3.6 * unit, gap = 3.2 * unit
            let matrixWidth = CGFloat(columns) * diameter + CGFloat(columns - 1) * gap
            let matrixRight = stopRect.minX - 16 * unit
            let matrixLeft = matrixRight - matrixWidth
            let audio = pow(CGFloat(max(0, min(1, level))), 0.75)
            let motion = effectivePhase * 0.45
            let age = modeAge
            for column in 0..<columns {
                let c = CGFloat(column)
                let activity: CGFloat
                switch mode {
                case .recording:
                    let travelling = (sin(motion - c * 0.8) + 1) / 2
                    let shimmer = (sin(motion * 0.7 + c * 1.9) + 1) / 2
                    activity = min(1, 0.18 + 0.82 * audio * (0.35 + 0.65 * travelling) + 0.14 * shimmer)
                case .transcribing:
                    activity = (sin(age * 7 - c * 0.7) + 1) / 2
                case .error:
                    activity = 0
                case .success:
                    activity = 0.8
                }
                let lit = 1 + Int((activity * CGFloat(rows - 1)).rounded())
                for row in 0..<rows {
                    // Строки считаются снизу вверх; вид перевёрнут по оси Y.
                    let x = matrixLeft + c * (diameter + gap)
                    let y = rect.midY + (CGFloat(rows) / 2 - 1 - CGFloat(row)) * (diameter + gap) - diameter / 2 + (diameter + gap) * 0
                    let isLit = row < lit
                    accent.withAlphaComponent(isLit ? 0.96 : 0.22).setFill()
                    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: diameter, height: diameter)).fill()
                }
            }

            // Микрофон слева от эквалайзера.
            if let mic = tintedMic(pointSize: 15 * unit, color: accent) {
                let size = mic.size
                mic.draw(in: NSRect(x: matrixLeft - 14 * unit - size.width, y: rect.midY - size.height / 2,
                                    width: size.width, height: size.height))
            }
        }
    }
}

// MARK: - Кадр индикатора для проверки внешнего вида

let RECORDING_HUD_STILL_ARGUMENT = "--render-hud-still"

/// Рисует один кадр индикатора в PNG на условном фоне рабочего стола (без запуска окна приложения).
/// Аргументы: <стиль> <режим: recording|transcribing|error> <уровень 0…1> <фаза> <фон: dark|light> <файл.png>
@MainActor
func renderRecordingHUDStill(arguments: [String]) throws {
    guard arguments.count == 6,
          let style = RecordingHUDAnimationStyle(rawValue: arguments[0]),
          let level = Float(arguments[2]), let phase = Double(arguments[3]) else {
        throw NSError(domain: "SuperDictateHUDStill", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "usage: --render-hud-still <bars|glow|listening> <recording|transcribing|success|error> <level> <phase> <dark|light> <out.png>"])
    }
    let mode: RecordingHUDMode = arguments[1] == "transcribing" ? .transcribing : arguments[1] == "success" ? .success : arguments[1] == "error" ? .error : .recording
    let size = RecordingHUDSize.standard.expandedSize(for: style)
    let margin: CGFloat = 24
    let canvas = NSSize(width: size.width + margin * 2, height: size.height + margin * 2)
    let pixelScale: CGFloat = 3

    let view = RecordingHUDView(frame: NSRect(origin: NSPoint(x: margin, y: margin), size: size))
    view.visualScale = RecordingHUDSize.standard.visualScale
    view.animationStyle = style
    view.recordingColor = .white
    view.transcribingColor = .white
    view.backgroundStyle = .dark
    view.mode = mode
    view.level = level
    view.phase = CGFloat(phase)
    view.revealProgress = 1
    view.transcribingElapsedOverride = mode == .transcribing ? CGFloat(phase / 10) : nil

    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                        pixelsWide: Int(canvas.width * pixelScale),
                                        pixelsHigh: Int(canvas.height * pixelScale),
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                        isPlanar: false, colorSpaceName: .deviceRGB,
                                        bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw NSError(domain: "SuperDictateHUDStill", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Could not create a bitmap."])
    }
    bitmap.size = canvas
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: pixelScale, y: pixelScale)
    (arguments[4] == "light" ? NSColor(calibratedWhite: 0.93, alpha: 1) : NSColor(calibratedWhite: 0.22, alpha: 1)).setFill()
    NSRect(origin: .zero, size: canvas).fill()
    context.cgContext.translateBy(x: margin, y: margin)
    view.displayIgnoringOpacity(NSRect(origin: .zero, size: size), in: context)
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "SuperDictateHUDStill", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG."])
    }
    try png.write(to: URL(fileURLWithPath: arguments[5]), options: .atomic)
}
