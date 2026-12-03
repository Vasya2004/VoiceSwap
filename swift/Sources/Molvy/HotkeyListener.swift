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

// MARK: - Hotkey listener
//
// Global event tap on the keyDown / keyUp / flagsChanged stream.
enum HotkeyRecordingDecision: Equatable {
    case accept(HotkeyChoice)
    case reject(String)
    case ignore
}

func hotkeyRecordingDecision(for event: HotkeyEventSnapshot) -> HotkeyRecordingDecision {
    if event.isAutoRepeat { return .ignore }

    if event.typeRawValue == CGEventType.flagsChanged.rawValue {
        guard let baseChoice = MODIFIER_HOTKEY_CHOICES.first(where: { $0.keycode == event.keycode }),
              let mask = baseChoice.modifierFlag,
              event.flags.contains(mask) else {
            return .ignore
        }
        guard let choice = recordableHotkeyChoice(forKeycode: event.keycode,
                                                  modifiers: event.flags) else {
            return .ignore
        }
        return .accept(choice)
    }

    guard event.typeRawValue == CGEventType.keyDown.rawValue else { return .ignore }
    guard let choice = recordableHotkeyChoice(
        forKeycode: event.keycode,
        modifiers: event.flags.intersection(HOTKEY_SHORTCUT_MODIFIER_MASK)
    ),
          !choice.isModifier else {
        return .reject("Escape is reserved for canceling dictation. Choose another key or shortcut.")
    }
    return .accept(choice)
}

enum HotkeyRecorderCaptureResult: Equatable {
    case candidate(HotkeyChoice)
    case reject(String)
    case cancel
    case ignore
}

struct HotkeyRecorderCaptureState {
    mutating func consume(_ event: HotkeyEventSnapshot) -> HotkeyRecorderCaptureResult {
        if event.typeRawValue == CGEventType.keyDown.rawValue,
           event.keycode == ESCAPE_KEYCODE {
            return .cancel
        }

        switch hotkeyRecordingDecision(for: event) {
        case .accept(let choice):
            return .candidate(choice)
        case .reject(let message):
            return .reject(message)
        case .ignore:
            return .ignore
        }
    }
}

func hotkeyFlags(from modifiers: NSEvent.ModifierFlags) -> CGEventFlags {
    var result: CGEventFlags = []
    if modifiers.contains(.control) { result.insert(.maskControl) }
    if modifiers.contains(.option) { result.insert(.maskAlternate) }
    if modifiers.contains(.shift) { result.insert(.maskShift) }
    if modifiers.contains(.command) { result.insert(.maskCommand) }
    if modifiers.contains(.function) { result.insert(.maskSecondaryFn) }
    return result
}

@MainActor
final class HotkeyListener {

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var transitionState = HotkeyTransitionState()

    /// User's current hotkey (set via Settings → Hotkey submenu).
    var hotkey: HotkeyChoice = hotkeyChoice(forKeycode: DEFAULT_HOTKEY_KEYCODE)
    var enterHotkey: HotkeyChoice = hotkeyChoice(forKeycode: RIGHT_COMMAND_KEYCODE,
                                                 modifiers: .maskAlternate)
    var alternateCompletionEnabled = true
    var historyHotkey: HotkeyChoice = hotkeyChoice(forKeycode: RIGHT_COMMAND_KEYCODE,
                                                   modifiers: .maskShift)
    var triggerMode: TriggerMode = .hold
    var pasteLastHotkey: HotkeyChoice?

    /// onPress fires when a recording should start (press in hold mode,
    /// or first press in toggle mode). onRelease fires when it should
    /// stop (release in hold mode, or second press in toggle mode).
    /// onCancel fires for Escape while a recording is active.
    var onPress: (() -> Void)?
    var onRelease: ((TimeInterval) -> Void)?
    var onReleaseAlternate: ((TimeInterval) -> Void)?
    var onCancel: (() -> Void)?
    var onShowHistory: (() -> Void)?
    var onPasteLast: (() -> Void)?
    /// Toggle mode: a press arrived while the app is busy (transcription
    /// in flight). The toggle did NOT flip. Play feedback so the user
    /// knows the press was received but rejected.
    var onRejectedBusyPress: (() -> Void)?
    var isRecordingActive: (() -> Bool)?
    /// Asks the app whether a new recording would actually start if
    /// onPress fired right now (ready, idle, not transcribing, not
    /// terminating). Toggle mode uses it so a press the app would
    /// silently discard doesn't flip the toggle state and leave the
    /// next press emitting a swallowed .release. nil (or no callback
    /// installed) is treated as "would start".
    var canStartRecording: (() -> Bool)?

    @discardableResult
    func start() -> Bool {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
            return true
        }

        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
                              | (1 << CGEventType.keyUp.rawValue)
                              | (1 << CGEventType.flagsChanged.rawValue)

        let opaqueSelf = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let listener = Unmanaged<HotkeyListener>.fromOpaque(userInfo).takeUnretainedValue()
                let snapshot = HotkeyEventSnapshot(
                    typeRawValue: type.rawValue,
                    keycode: CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)),
                    flagsRawValue: event.flags.rawValue,
                    isAutoRepeat: type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                )
                let shouldSuppress = MainActor.assumeIsolated {
                    listener.handleTapCallback(snapshot)
                }
                return shouldSuppress ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: opaqueSelf
        ) else {
            log("CGEvent.tapCreate failed — Input Monitoring permission missing?")
            return false
        }

        self.tap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        log("HotkeyListener: tap active (watching \(hotkey.name))")
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        transitionState.resetAll()
    }

    /// Replace the current hotkey choice. Safe to call at runtime —
    /// the tap stays bound, only the per-event filter changes.
    func setHotkey(_ choice: HotkeyChoice) {
        guard choice != hotkey else { return }
        self.hotkey = choice
        self.transitionState.resetAll()
        log("HotkeyListener: hotkey changed → \(choice.name)")
    }

    func setEnterHotkey(_ choice: HotkeyChoice) {
        guard choice != enterHotkey else { return }
        enterHotkey = choice
        transitionState.resetAll()
        log("HotkeyListener: alternate completion hotkey changed → \(choice.name)")
    }

    func setAlternateCompletionEnabled(_ enabled: Bool) {
        guard enabled != alternateCompletionEnabled else { return }
        alternateCompletionEnabled = enabled
        transitionState.resetAll()
        log("HotkeyListener: alternate completion → \(enabled ? "enabled" : "disabled")")
    }

    func setHistoryHotkey(_ choice: HotkeyChoice) {
        guard choice != historyHotkey else { return }
        historyHotkey = choice
        transitionState.resetAll()
        log("HotkeyListener: history hotkey changed → \(choice.name)")
    }

    func setPasteLastHotkey(_ choice: HotkeyChoice?) {
        guard choice != pasteLastHotkey else { return }
        pasteLastHotkey = choice
        transitionState.resetAll()
        log("HotkeyListener: paste-last hotkey → \(choice?.name ?? "off")")
    }

    func setTriggerMode(_ mode: TriggerMode) {
        guard mode != triggerMode else { return }
        // Reset toggle state when switching modes so we don't get
        // stuck in mid-toggle from a previous session.
        transitionState.resetToggleState()
        triggerMode = mode
        log("HotkeyListener: trigger mode → \(mode.rawValue)")
    }

    private func handleTapCallback(_ event: HotkeyEventSnapshot) -> Bool {
        if event.typeRawValue == CGEventType.tapDisabledByTimeout.rawValue
            || event.typeRawValue == CGEventType.tapDisabledByUserInput.rawValue {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                log("HotkeyListener: event tap re-enabled after \(event.typeRawValue); key state reset")
            }
            transitionState.resetKeyTracking()
            // In hold mode the key-up that should end a recording may have been lost
            // while the tap was off. Ask the app to finish if the key is no longer held.
            if triggerMode == .hold, isRecordingActive?() == true {
                let hotkey = hotkey
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    let held = CGEventSource.keyState(.combinedSessionState, key: hotkey.keycode)
                    if !held { self?.onRelease?(ProcessInfo.processInfo.systemUptime) }
                }
            }
            return false
        }

        let result = transitionState.transition(for: event,
                                                hotkey: hotkey,
                                                enterHotkey: enterHotkey,
                                                alternateCompletionEnabled: alternateCompletionEnabled,
                                                historyHotkey: historyHotkey,
                                                pasteLastHotkey: pasteLastHotkey,
                                                triggerMode: triggerMode,
                                                isRecording: isRecordingActive?() ?? false,
                                                canStartRecording: canStartRecording?() ?? true)
        dispatchHotkeyActions(result.actions)
        return result.suppress
    }

    private func dispatchHotkeyActions(_ actions: [HotkeyTransitionAction]) {
        guard !actions.isEmpty else { return }
        let detectedAt = ProcessInfo.processInfo.systemUptime

        Task { @MainActor [weak self] in
            self?.performHotkeyActions(actions, detectedAt: detectedAt)
        }
    }

    private func performHotkeyActions(_ actions: [HotkeyTransitionAction], detectedAt: TimeInterval) {
        for action in actions {
            switch action {
            case .press: onPress?()
            case .release: onRelease?(detectedAt)
            case .releaseAlternate: onReleaseAlternate?(detectedAt)
            case .cancel: onCancel?()
            case .showHistory: onShowHistory?()
            case .pasteLast: onPasteLast?()
            case .rejectedBusyPress: onRejectedBusyPress?()
            }
        }
    }

    /// Called when the recording stops via a path other than the
    /// hotkey (auto-release at max duration, app quitting, etc.) so
    /// toggle mode doesn't end up offset by one.
    func resetToggleState() {
        transitionState.resetToggleState()
    }
}
