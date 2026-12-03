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
// Right Option is a modifier so it doesn't fire keyDown — we watch
// flagsChanged and diff the .option flag.

struct HotkeyEventSnapshot: Sendable {
    let typeRawValue: UInt32
    let keycode: CGKeyCode
    let flagsRawValue: UInt64
    let isAutoRepeat: Bool

    var flags: CGEventFlags {
        CGEventFlags(rawValue: flagsRawValue)
    }
}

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

enum HotkeyTransitionAction: Equatable, Sendable {
    case press
    case release
    case releaseAlternate
    case cancel
    case showHistory
    /// Insert the most recent transcript into the focused field.
    case pasteLast
    /// Toggle mode: the press was suppressed because the app is busy
    /// (transcription in flight). Does NOT flip toggle state. Lets the
    /// app play feedback so the user knows the press was received.
    case rejectedBusyPress
}

struct HotkeyTransitionResult: Equatable, Sendable {
    let suppress: Bool
    let actions: [HotkeyTransitionAction]

    static let pass = HotkeyTransitionResult(suppress: false, actions: [])
    static let suppressOnly = HotkeyTransitionResult(suppress: true, actions: [])
}

struct RepeatedTriggerGate {
    private var lastAcceptedAt: TimeInterval?

    mutating func accept(at now: TimeInterval, minimumInterval: TimeInterval) -> Bool {
        if let lastAcceptedAt,
           now >= lastAcceptedAt,
           now - lastAcceptedAt < minimumInterval {
            return false
        }
        lastAcceptedAt = now
        return true
    }
}

enum HotkeyShortcutEdge: Equatable {
    case press
    case release
    case suppress
    case pass
}

struct HotkeyShortcutResult: Equatable {
    let edge: HotkeyShortcutEdge
    let suppress: Bool

    static let pass = HotkeyShortcutResult(edge: .pass, suppress: false)
    static let suppressOnly = HotkeyShortcutResult(edge: .suppress, suppress: true)

    static func press(suppress: Bool) -> HotkeyShortcutResult {
        HotkeyShortcutResult(edge: .press, suppress: suppress)
    }

    static func release(suppress: Bool) -> HotkeyShortcutResult {
        HotkeyShortcutResult(edge: .release, suppress: suppress)
    }
}

struct HotkeyShortcutState {
    private var primaryModifierDown = false
    private var shortcutDown = false

    var isEngaged: Bool { primaryModifierDown || shortcutDown }

    mutating func reset() {
        primaryModifierDown = false
        shortcutDown = false
    }

    mutating func consume(_ event: HotkeyEventSnapshot,
                          shortcut: HotkeyChoice) -> HotkeyShortcutResult {
        if !shortcut.isModifier {
            guard event.keycode == shortcut.keycode else { return .pass }
            if event.typeRawValue == CGEventType.keyDown.rawValue {
                guard !event.isAutoRepeat else { return shortcutDown ? .suppressOnly : .pass }
                let modifiers = event.flags.intersection(HOTKEY_SHORTCUT_MODIFIER_MASK)
                guard modifiers == shortcut.requiredModifiers else { return .pass }
                shortcutDown = true
                return .press(suppress: true)
            }
            if event.typeRawValue == CGEventType.keyUp.rawValue, shortcutDown {
                shortcutDown = false
                return .release(suppress: true)
            }
            return .pass
        }

        guard event.typeRawValue == CGEventType.flagsChanged.rawValue,
              let primaryMask = shortcut.modifierFlag else {
            return .pass
        }

        let eventModifier = MODIFIER_HOTKEY_CHOICES.first(where: { $0.keycode == event.keycode })
        let isRequiredModifierEvent = eventModifier?.modifierFlag.map {
            shortcut.requiredModifiers.contains($0)
        } ?? false
        let isRelevant = event.keycode == shortcut.keycode || isRequiredModifierEvent
        guard isRelevant else { return .pass }

        if event.keycode == shortcut.keycode {
            if primaryModifierDown {
                primaryModifierDown = false
            } else if event.flags.contains(primaryMask) {
                primaryModifierDown = true
            }
        }

        let expectedModifiers = shortcut.requiredModifiers.union(primaryMask)
        let requirementsMet = event.flags.intersection(HOTKEY_SHORTCUT_MODIFIER_MASK)
            == expectedModifiers
        let isNowDown = primaryModifierDown && requirementsMet
        if isNowDown, !shortcutDown {
            shortcutDown = true
            // Modifier-only chords are observed rather than consumed so
            // incomplete prefixes such as Shift keep working in the frontmost
            // app. A single-modifier shortcut remains fully intercepted.
            return .press(suppress: shortcut.requiredModifiers.isEmpty)
        }
        if shortcutDown, !isNowDown {
            shortcutDown = false
            return .release(suppress: shortcut.requiredModifiers.isEmpty)
        }
        if shortcutDown, shortcut.requiredModifiers.isEmpty {
            return .suppressOnly
        }
        return .pass
    }
}

struct HotkeyTransitionState {
    private var standardShortcutState = HotkeyShortcutState()
    private var enterShortcutState = HotkeyShortcutState()
    private var historyShortcutState = HotkeyShortcutState()
    private var pasteLastShortcutState = HotkeyShortcutState()
    // In toggle mode, Right Command begins a dictation.  A subsequent
    // Right Option press is the explicit "finish and send" gesture.
    // Keep its own state so the paired modifier release is swallowed too.
    private var rightOptionCompletionState = HotkeyShortcutState()
    // Windows-layout keyboards do not always expose their physical right Alt
    // as macOS keycode 61.  Some controllers report it as the generic/left
    // Option keycode 58, so track that compatible completion key separately.
    private var compatibleOptionCompletionState = HotkeyShortcutState()
    // A number of Windows keyboard controllers expose the physical key in the
    // Right Option position as macOS Fn instead of Option.
    private var fnCompletionState = HotkeyShortcutState()
    private var toggleActive = false
    private var suppressEscapeKeyUp = false

    mutating func resetAll() {
        standardShortcutState.reset()
        enterShortcutState.reset()
        historyShortcutState.reset()
        pasteLastShortcutState.reset()
        rightOptionCompletionState.reset()
        compatibleOptionCompletionState.reset()
        fnCompletionState.reset()
        toggleActive = false
        suppressEscapeKeyUp = false
    }

    mutating func resetToggleState() {
        toggleActive = false
    }

    /// Forget which keys are held. Used after macOS disabled the event tap
    /// (timeout or user input): key-up events delivered while it was off are lost,
    /// so the tracked "down" states can no longer be trusted. Toggle state stays.
    mutating func resetKeyTracking() {
        let toggle = toggleActive
        resetAll()
        toggleActive = toggle
    }

    /// `canStartRecording` mirrors the app-side guard on handlePress
    /// (ready, not recording, not busy, not terminating). Toggle mode
    /// consults it before flipping state — see the `.toggle` case.
    /// Defaults to true so hold-mode behaviour and existing callers
    /// are unchanged.
    mutating func transition(
        for event: HotkeyEventSnapshot,
        hotkey: HotkeyChoice,
        enterHotkey: HotkeyChoice = hotkeyChoice(forKeycode: RIGHT_COMMAND_KEYCODE,
                                                 modifiers: .maskAlternate),
        alternateCompletionEnabled: Bool = true,
        historyHotkey: HotkeyChoice = hotkeyChoice(forKeycode: RIGHT_COMMAND_KEYCODE,
                                                   modifiers: .maskShift),
        pasteLastHotkey: HotkeyChoice? = nil,
        triggerMode: TriggerMode,
        isRecording: Bool,
        canStartRecording: Bool = true
    ) -> HotkeyTransitionResult {
        if event.keycode == ESCAPE_KEYCODE {
            return transitionEscape(for: event, isRecording: isRecording)
        }

        if let history = transitionHistoryShortcut(for: event,
                                                    isRecording: isRecording,
                                                    historyHotkey: historyHotkey) {
            return history
        }

        if let pasteLastHotkey,
           let pasteLast = transitionPasteLastShortcut(for: event,
                                                       isRecording: isRecording,
                                                       pasteLastHotkey: pasteLastHotkey) {
            return pasteLast
        }

        if let completion = transitionOptionCompletion(for: event,
                                                        hotkey: hotkey,
                                                        alternateCompletionEnabled: alternateCompletionEnabled,
                                                        triggerMode: triggerMode,
                                                        isRecording: isRecording) {
            return completion
        }

        if alternateCompletionEnabled,
           !hotkeyIsModifierPrefix(hotkey, of: enterHotkey) {
            if let completion = transitionEnterShortcut(for: event,
                                                         isRecording: isRecording,
                                                         enterHotkey: enterHotkey) {
                return completion
            }
        }

        let shortcutResult = standardShortcutState.consume(event, shortcut: hotkey)

        switch triggerMode {
        case .hold:
            var actions: [HotkeyTransitionAction] = []
            if shortcutResult.edge == .press { actions.append(.press) }
            if shortcutResult.edge == .release { actions.append(.release) }
            guard shortcutResult.edge != .pass || shortcutResult.suppress else { return .pass }
            return HotkeyTransitionResult(suppress: shortcutResult.suppress, actions: actions)
        case .toggle:
            // Toggle mode: every press flips between "start recording"
            // and "stop recording". Releases are no-ops.
            guard shortcutResult.edge != .pass else {
                return shortcutResult.suppress ? .suppressOnly : .pass
            }
            guard shortcutResult.edge == .press else {
                return shortcutResult.suppress ? .suppressOnly : .pass
            }
            if toggleActive {
                toggleActive = false
                return HotkeyTransitionResult(suppress: shortcutResult.suppress, actions: [.release])
            }
            // A press the app will reject (model loading, a
            // transcription in flight, terminating) must not flip the
            // toggle. Otherwise the rejected press strands
            // toggleActive at true, the NEXT press emits a .release
            // the app discards, and only the third press records —
            // with zero feedback in between. Same gate-callback
            // pattern Escape uses via isRecording.
            // .rejectedBusyPress lets the app play feedback without
            // flipping toggle state — handlePress() is never reached
            // in toggle mode because the state machine gates it here.
            guard canStartRecording else {
                return HotkeyTransitionResult(suppress: shortcutResult.suppress,
                                              actions: [.rejectedBusyPress])
            }
            toggleActive = true
            return HotkeyTransitionResult(suppress: shortcutResult.suppress, actions: [.press])
        }
    }

    private mutating func transitionHistoryShortcut(
        for event: HotkeyEventSnapshot,
        isRecording: Bool,
        historyHotkey: HotkeyChoice
    ) -> HotkeyTransitionResult? {
        let shortcutResult = historyShortcutState.consume(event, shortcut: historyHotkey)
        switch shortcutResult.edge {
        case .press:
            standardShortcutState.reset()
            enterShortcutState.reset()
            if !isRecording {
                toggleActive = false
            }
            return HotkeyTransitionResult(suppress: shortcutResult.suppress,
                                          actions: [.showHistory])
        case .release, .suppress:
            return shortcutResult.suppress ? .suppressOnly : nil
        case .pass:
            return nil
        }
    }

    private mutating func transitionPasteLastShortcut(
        for event: HotkeyEventSnapshot,
        isRecording: Bool,
        pasteLastHotkey: HotkeyChoice
    ) -> HotkeyTransitionResult? {
        let shortcutResult = pasteLastShortcutState.consume(event, shortcut: pasteLastHotkey)
        switch shortcutResult.edge {
        case .press where !isRecording:
            return HotkeyTransitionResult(suppress: shortcutResult.suppress, actions: [.pasteLast])
        case .press, .release, .suppress:
            return shortcutResult.suppress ? .suppressOnly : nil
        case .pass:
            return nil
        }
    }

    private mutating func transitionEnterShortcut(
        for event: HotkeyEventSnapshot,
        isRecording: Bool,
        enterHotkey: HotkeyChoice
    ) -> HotkeyTransitionResult? {
        guard isRecording || enterShortcutState.isEngaged else { return nil }
        let shortcutResult = enterShortcutState.consume(event, shortcut: enterHotkey)
        switch shortcutResult.edge {
        case .press where isRecording:
            standardShortcutState.reset()
            toggleActive = false
            return HotkeyTransitionResult(suppress: shortcutResult.suppress,
                                          actions: [.releaseAlternate])
        case .press, .release, .suppress:
            return shortcutResult.suppress ? .suppressOnly : nil
        case .pass:
            return nil
        }
    }

    /// Toggle dictation normally starts with a single Right Command press and
    /// ends with the next Right Command press.  While it is recording, Right
    /// Option is a faster alternate finish gesture: it inserts the transcript
    /// and presses Return after transcription. Windows keyboards can surface
    /// their physical right-side modifier as Option keycode 58 or Fn keycode
    /// 63, so both compatible codes are accepted too. It deliberately applies only to the default
    /// unmodified Right Command hotkey, so custom hotkeys keep their configured
    /// shortcuts unchanged.
    private mutating func transitionOptionCompletion(
        for event: HotkeyEventSnapshot,
        hotkey: HotkeyChoice,
        alternateCompletionEnabled: Bool,
        triggerMode: TriggerMode,
        isRecording: Bool
    ) -> HotkeyTransitionResult? {
        let rightOption = hotkeyChoice(forKeycode: RIGHT_OPTION_KEYCODE)
        let compatibleOption = hotkeyChoice(forKeycode: LEFT_OPTION_KEYCODE)
        let fn = hotkeyChoice(forKeycode: FN_KEYCODE)
        guard alternateCompletionEnabled,
              triggerMode == .toggle,
              hotkey.keycode == RIGHT_COMMAND_KEYCODE,
              hotkey.requiredModifiers.isEmpty,
              hotkey.isModifier,
              (isRecording
               || rightOptionCompletionState.isEngaged
               || compatibleOptionCompletionState.isEngaged
               || fnCompletionState.isEngaged) else {
            return nil
        }

        let shortcutResult: HotkeyShortcutResult
        if event.keycode == RIGHT_OPTION_KEYCODE || rightOptionCompletionState.isEngaged {
            shortcutResult = rightOptionCompletionState.consume(event, shortcut: rightOption)
        } else if event.keycode == LEFT_OPTION_KEYCODE || compatibleOptionCompletionState.isEngaged {
            shortcutResult = compatibleOptionCompletionState.consume(event, shortcut: compatibleOption)
        } else if event.keycode == FN_KEYCODE || fnCompletionState.isEngaged {
            shortcutResult = fnCompletionState.consume(event, shortcut: fn)
        } else {
            return nil
        }
        switch shortcutResult.edge {
        case .press where isRecording:
            standardShortcutState.reset()
            enterShortcutState.reset()
            toggleActive = false
            return HotkeyTransitionResult(suppress: true, actions: [.releaseAlternate])
        case .press, .release, .suppress:
            return shortcutResult.suppress ? .suppressOnly : nil
        case .pass:
            return nil
        }
    }

    private mutating func transitionEscape(
        for event: HotkeyEventSnapshot,
        isRecording: Bool
    ) -> HotkeyTransitionResult {
        if event.typeRawValue == CGEventType.keyDown.rawValue {
            if event.isAutoRepeat, suppressEscapeKeyUp {
                return .suppressOnly
            }
            guard isRecording else { return .pass }
            suppressEscapeKeyUp = true
            return event.isAutoRepeat
                ? .suppressOnly
                : HotkeyTransitionResult(suppress: true, actions: [.cancel])
        }

        if event.typeRawValue == CGEventType.keyUp.rawValue, suppressEscapeKeyUp {
            suppressEscapeKeyUp = false
            return .suppressOnly
        }

        return .pass
    }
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
