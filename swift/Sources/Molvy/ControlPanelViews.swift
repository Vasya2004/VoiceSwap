import MolvyCore
import AppKit
import AVFoundation
import CoreAudio
import AudioToolbox

/// Sections of the Molvy window (the sidebar).
enum ControlPanelHubSection: Int, CaseIterable {
    case home, history, dictionary, stats
}

/// Panes of the settings sheet that opens over the window.
enum ControlPanelSettingsPane: Int, CaseIterable {
    case general, shortcuts, dictation, audio, indicator, model, permissions, about
}

/// A layer-backed rectangle whose colours follow the light/dark appearance.
final class MolvySurfaceView: NSView {
    var fill: NSColor? { didSet { needsDisplay = true } }
    var border: NSColor? { didSet { needsDisplay = true } }
    var radius: CGFloat { didSet { needsDisplay = true } }

    init(fill: NSColor?, border: NSColor? = nil, radius: CGFloat = 0) {
        self.fill = fill
        self.border = border
        self.radius = radius
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: border == nil ? 0 : 0.5, dy: border == nil ? 0 : 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if let fill {
            fill.setFill()
            path.fill()
        }
        if let border {
            border.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// The Molvy mark: the lit tech-orange capsule with the "voice → text" sign.
final class MolvyMarkView: NSView {
    private let size: NSSize

    init(height: CGFloat) {
        size = NSSize(width: (height * 560 / 230).rounded(), height: height)
        super.init(frame: NSRect(origin: .zero, size: size))
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityLabel("Molvy")
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize { size }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
        let rect = bounds
        let pill = CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
        context.saveGState()
        context.addPath(pill)
        context.clip()
        let colors = [MolvyBrand.accent, MolvyBrand.accent, MolvyBrand.accentCore].map(\.cgColor) as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.2, 1]) {
            context.drawLinearGradient(gradient,
                                       start: CGPoint(x: rect.minX + rect.width * 0.1, y: rect.maxY + rect.height * 0.17),
                                       end: CGPoint(x: rect.maxX - rect.width * 0.07, y: rect.minY - rect.height * 0.26),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        context.restoreGState()

        // Same geometry as icon/render-final.swift, on a 560×230 capsule.
        let k = rect.height / 230
        context.setFillColor(NSColor.white.cgColor)
        for (x, h) in [(175.0, 60.0), (215.0, 120.0), (255.0, 80.0)] {
            let bar = CGRect(x: rect.minX + x * k, y: rect.minY + (115 - h / 2) * k, width: 22 * k, height: h * k)
            context.addPath(CGPath(roundedRect: bar, cornerWidth: 11 * k, cornerHeight: 11 * k, transform: nil))
        }
        for x in [306.0, 334.0, 362.0] {
            context.addEllipse(in: CGRect(x: rect.minX + (x - 11) * k, y: rect.minY + 104 * k, width: 22 * k, height: 22 * k))
        }
        context.fillPath()
    }
}

/// Seven-day bar chart for the statistics section.
final class MolvyBarChartView: NSView {
    var values: [Double] = [] { didSet { needsDisplay = true } }
    var labels: [String] = [] { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard !values.isEmpty else { return }
        let labelHeight: CGFloat = 20
        let plotHeight = bounds.height - labelHeight
        let gap: CGFloat = 14
        let count = CGFloat(values.count)
        let barWidth = max(4, (bounds.width - gap * (count - 1)) / count)
        let maximum = values.max() ?? 0
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: MolvyBrand.inkMuted,
        ]
        for (index, value) in values.enumerated() {
            let x = CGFloat(index) * (barWidth + gap)
            let height = maximum > 0 && value > 0 ? max(4, plotHeight * CGFloat(value / maximum)) : 3
            let bar = NSRect(x: x, y: plotHeight - height, width: barWidth, height: height)
            let color: NSColor = value > 0 && value == maximum ? MolvyBrand.accent
                : MolvyBrand.accentCore.withAlphaComponent(value > 0 ? 1 : 0.35)
            color.setFill()
            NSBezierPath(roundedRect: bar, xRadius: min(6, barWidth / 2), yRadius: min(6, barWidth / 2)).fill()
            if index < labels.count {
                let text = NSAttributedString(string: labels[index], attributes: labelAttributes)
                let size = text.size()
                text.draw(at: NSPoint(x: x + (barWidth - size.width) / 2, y: plotHeight + 5))
            }
        }
    }
}

let CONTROL_PANEL_STILL_ARGUMENT = "--render-control-panel-still"

/// Renders one screen of the control panel to PNG without opening a window on screen.
/// Arguments: <home|history|dictionary|stats|settings-<pane>> <light|dark> <out.png>
@MainActor
func renderControlPanelStill(arguments: [String]) throws {
    guard arguments.count == 3 else {
        throw NSError(domain: "MolvyPanelStill", code: 1, userInfo: [NSLocalizedDescriptionKey:
            "usage: --render-control-panel-still <home|history|dictionary|stats|settings-general…> <light|dark> <out.png>"])
    }
    let panes: [String: ControlPanelSettingsPane] = [
        "general": .general, "shortcuts": .shortcuts, "dictation": .dictation, "audio": .audio,
        "indicator": .indicator, "model": .model, "permissions": .permissions, "about": .about,
    ]
    let hubs: [String: ControlPanelHubSection] = ["home": .home, "history": .history,
                                                  "dictionary": .dictionary, "stats": .stats]
    let panel = MolvyControlPanelApp()
    let screen = arguments[0]
    if screen.hasPrefix("settings-") {
        guard let pane = panes[String(screen.dropFirst("settings-".count))] else {
            throw NSError(domain: "MolvyPanelStill", code: 2, userInfo: [NSLocalizedDescriptionKey: "unknown pane"])
        }
        panel.settingsPane = pane
        panel.settingsDraft = ControlPanelSettingsDraft(settings: Settings.shared)
    } else {
        guard let hub = hubs[screen] else {
            throw NSError(domain: "MolvyPanelStill", code: 3, userInfo: [NSLocalizedDescriptionKey: "unknown screen"])
        }
        panel.hubSection = hub
    }
    let size = NSRect(x: 0, y: 0, width: 900, height: 620)
    let window = NSWindow(contentRect: size, styleMask: [.titled, .fullSizeContentView],
                          backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: arguments[1] == "dark" ? .darkAqua : .aqua)
    let view = panel.makeContentView()
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        throw NSError(domain: "MolvyPanelStill", code: 4, userInfo: [NSLocalizedDescriptionKey: "no bitmap"])
    }
    window.appearance?.performAsCurrentDrawingAppearance {
        view.cacheDisplay(in: view.bounds, to: bitmap)
    }
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "MolvyPanelStill", code: 5, userInfo: [NSLocalizedDescriptionKey: "PNG encode failed"])
    }
    try png.write(to: URL(fileURLWithPath: arguments[2]), options: .atomic)
}

/// Live input level for the microphone check: a row of rounded segments.
final class MicLevelMeterView: NSView {
    var level: CGFloat = 0 { didSet { needsDisplay = true } }
    private let segments = 14

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: 126, height: 14) }

    override func draw(_ dirtyRect: NSRect) {
        let gap: CGFloat = 3
        let width = (bounds.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
        let lit = Int((level * CGFloat(segments)).rounded())
        for index in 0..<segments {
            let rect = NSRect(x: CGFloat(index) * (width + gap), y: 0, width: width, height: bounds.height)
            let color: NSColor = index < lit
                ? (index >= segments - 2 ? MolvyBrand.warning : (index >= segments / 2 ? MolvyBrand.accentCore : MolvyBrand.accent))
                : MolvyBrand.surface2
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: width / 2, yRadius: width / 2).fill()
        }
        setAccessibilityValue(NSNumber(value: Double(level)))
    }
}

/// Listens to one input device and reports its level (0…1) on the main queue.
/// Used only by the control panel's microphone check; nothing is recorded.
final class MicLevelTester {
    private let engine = AVAudioEngine()

    func start(deviceID: AudioDeviceID?, onLevel: @escaping @Sendable (Float) -> Void) throws {
        let input = engine.inputNode
        if var deviceID, let unit = input.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "MolvyMicTest", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No audio input is available."])
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let count = Int(buffer.frameLength)
            var sum: Float = 0
            for index in 0..<count { sum += samples[index] * samples[index] }
            let rms = (sum / Float(count)).squareRoot()
            let decibels = 20 * log10(max(rms, 0.000_001))
            let level = max(0, min(1, (decibels + 55) / 50))
            DispatchQueue.main.async { onLevel(level) }
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
