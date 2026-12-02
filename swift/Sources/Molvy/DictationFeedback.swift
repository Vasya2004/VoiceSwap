import AppKit
import Accelerate

/// Peak and RMS level of a captured clip, in dBFS. Logged for every dictation so an
/// empty result can be told apart: a silent microphone versus speech that was not recognized.
struct AudioLevelSummary: Equatable {
    let peakDBFS: Float
    let rmsDBFS: Float

    /// Below this peak the microphone delivered (near) digital silence.
    static let silencePeakDBFS: Float = -50

    var isSilent: Bool { peakDBFS < Self.silencePeakDBFS }

    var logDescription: String {
        String(format: "peak %.1f dBFS, rms %.1f dBFS", peakDBFS, rmsDBFS)
    }

    static func measure(_ samples: [Float]) -> AudioLevelSummary {
        guard !samples.isEmpty else { return AudioLevelSummary(peakDBFS: -120, rmsDBFS: -120) }
        var peak: Float = 0
        var rms: Float = 0
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            vDSP_maxmgv(base, 1, &peak, vDSP_Length(buffer.count))
            vDSP_rmsqv(base, 1, &rms, vDSP_Length(buffer.count))
        }
        func decibels(_ value: Float) -> Float { max(-120, 20 * log10(max(value, 1e-6))) }
        return AudioLevelSummary(peakDBFS: decibels(peak), rmsDBFS: decibels(rms))
    }
}

/// Why a dictation produced no text, for the notice above the indicator.
enum EmptyDictationReason: Equatable {
    case noAudio
    case nothingRecognized

    init(level: AudioLevelSummary) {
        self = level.isSilent ? .noAudio : .nothingRecognized
    }

    func message(language: InterfaceLanguage) -> String {
        switch self {
        case .noAudio:
            return localizedText("Микрофон не дал звука", "The microphone gave no sound", language: language)
        case .nothingRecognized:
            return localizedText("Ничего не распознано", "Nothing was recognized", language: language)
        }
    }
}

/// A short dark notice shown just above the recording indicator, then faded out.
/// It never takes focus or mouse clicks.
@MainActor
final class DictationNoticePanel {
    static let shared = DictationNoticePanel()

    private var panel: NSPanel?
    private var label: NSTextField?
    private var hideWorkItem: DispatchWorkItem?

    func show(_ text: String, centeredAboveX midX: CGFloat, y: CGFloat, seconds: TimeInterval = 2.8) {
        let panel = panel ?? makePanel()
        self.panel = panel
        guard let label else { return }
        label.stringValue = text
        let textSize = label.intrinsicContentSize
        let size = NSSize(width: ceil(textSize.width) + 28, height: 30)
        panel.setFrame(NSRect(x: midX - size.width / 2, y: y, width: size.width, height: size.height), display: true)
        hideWorkItem?.cancel()
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                if panel.alphaValue < 0.01 { panel.orderOut(nil) }
            }
        })
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 30),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let background = MolvySurfaceView(fill: MolvyBrand.hudSurface.withAlphaComponent(0.94),
                                          border: NSColor.white.withAlphaComponent(0.12), radius: 15)
        background.translatesAutoresizingMaskIntoConstraints = true
        background.autoresizingMask = [.width, .height]
        panel.contentView = background

        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: background.centerYAnchor),
        ])
        self.label = label
        return panel
    }
}
