import CoreGraphics
import Foundation

// Hotkey model and the pure press/release state machine the event tap feeds.
// No event tap, AppKit or settings here: every transition is testable.

public let DEFAULT_HOTKEY_KEYCODE: CGKeyCode = 54  // Right Command
public let RIGHT_COMMAND_KEYCODE: CGKeyCode = 54
public let LEFT_COMMAND_KEYCODE: CGKeyCode = 55
public let RIGHT_OPTION_KEYCODE: CGKeyCode = 61
public let LEFT_OPTION_KEYCODE: CGKeyCode = 58
public let RIGHT_SHIFT_KEYCODE: CGKeyCode = 60
public let FN_KEYCODE: CGKeyCode = 63
public let ESCAPE_KEYCODE: CGKeyCode = 53
public let RETURN_KEYCODE: CGKeyCode = 36

/// A global dictation shortcut: either one modifier key or a regular
/// keyboard key with an optional Control/Option/Shift/Command chord.
public struct HotkeyChoice: Equatable, Sendable {
    public let name: String
    public let keycode: CGKeyCode
    public let isModifier: Bool
    /// Which CGEventFlags mask bit fires for this modifier (nil for non-modifiers).
    public let modifierFlag: CGEventFlags?
    /// Modifier keys required alongside a non-modifier key.
    public let requiredModifiers: CGEventFlags

    public init(name: String,
         keycode: CGKeyCode,
         isModifier: Bool,
         modifierFlag: CGEventFlags?,
         requiredModifiers: CGEventFlags = []) {
        self.name = name
        self.keycode = keycode
        self.isModifier = isModifier
        self.modifierFlag = modifierFlag
        self.requiredModifiers = requiredModifiers.intersection(HOTKEY_SHORTCUT_MODIFIER_MASK)
    }
}

public let HOTKEY_SHORTCUT_MODIFIER_MASK: CGEventFlags = [
    .maskControl,
    .maskAlternate,
    .maskShift,
    .maskCommand,
    .maskSecondaryFn,
]

public let MODIFIER_HOTKEY_CHOICES: [HotkeyChoice] = [
    HotkeyChoice(name: "Left Control", keycode: 59, isModifier: true, modifierFlag: .maskControl),
    HotkeyChoice(name: "Right Control", keycode: 62, isModifier: true, modifierFlag: .maskControl),
    HotkeyChoice(name: "Left Option", keycode: 58, isModifier: true, modifierFlag: .maskAlternate),
    HotkeyChoice(name: "Right Option", keycode: 61, isModifier: true, modifierFlag: .maskAlternate),
    HotkeyChoice(name: "Left Shift", keycode: 56, isModifier: true, modifierFlag: .maskShift),
    HotkeyChoice(name: "Right Shift", keycode: 60, isModifier: true, modifierFlag: .maskShift),
    HotkeyChoice(name: "Left Command", keycode: 55, isModifier: true, modifierFlag: .maskCommand),
    HotkeyChoice(name: "Right Command", keycode: 54, isModifier: true, modifierFlag: .maskCommand),
    HotkeyChoice(name: "Fn", keycode: FN_KEYCODE, isModifier: true, modifierFlag: .maskSecondaryFn),
]

public let FUNCTION_KEY_NAMES_BY_KEYCODE: [CGKeyCode: String] = [
    122: "F1",
    120: "F2",
    99: "F3",
    118: "F4",
    96: "F5",
    97: "F6",
    98: "F7",
    100: "F8",
    101: "F9",
    109: "F10",
    103: "F11",
    111: "F12",
    105: "F13",
    107: "F14",
    113: "F15",
    106: "F16",
    64: "F17",
    79: "F18",
    80: "F19",
    90: "F20",
]

public let HOTKEY_CHOICES: [HotkeyChoice] = [
    MODIFIER_HOTKEY_CHOICES.first(where: { $0.keycode == 62 })!,
    MODIFIER_HOTKEY_CHOICES.first(where: { $0.keycode == 61 })!,
    MODIFIER_HOTKEY_CHOICES.first(where: { $0.keycode == 54 })!,
    HotkeyChoice(name: "F5",            keycode: 96,  isModifier: false, modifierFlag: nil),
    HotkeyChoice(name: "F6",            keycode: 97,  isModifier: false, modifierFlag: nil),
    HotkeyChoice(name: "F13",           keycode: 105, isModifier: false, modifierFlag: nil),
    HotkeyChoice(name: "F18",           keycode: 79,  isModifier: false, modifierFlag: nil),
    HotkeyChoice(name: "F19",           keycode: 80,  isModifier: false, modifierFlag: nil),
]

public let HOTKEY_KEY_NAMES_BY_KEYCODE: [CGKeyCode: String] = [
    0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
    11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
    20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
    29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "Return",
    37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
    46: "M", 47: ".", 48: "Tab", 49: "Space", 50: "`", 51: "Delete", 53: "Escape",
    65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 71: "Clear", 75: "Keypad /",
    76: "Enter", 78: "Keypad -", 81: "Keypad =", 82: "Keypad 0", 83: "Keypad 1",
    84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5", 88: "Keypad 6",
    89: "Keypad 7", 91: "Keypad 8", 92: "Keypad 9", 114: "Help", 115: "Home",
    116: "Page Up", 117: "Forward Delete", 119: "End", 121: "Page Down", 123: "Left Arrow",
    124: "Right Arrow", 125: "Down Arrow", 126: "Up Arrow",
]

public func hotkeyKeyName(for keycode: CGKeyCode) -> String {
    FUNCTION_KEY_NAMES_BY_KEYCODE[keycode]
        ?? HOTKEY_KEY_NAMES_BY_KEYCODE[keycode]
        ?? "Key \(keycode)"
}

public func hotkeyModifierSymbols(_ flags: CGEventFlags) -> String {
    var result = ""
    if flags.contains(.maskControl) { result += "⌃" }
    if flags.contains(.maskAlternate) { result += "⌥" }
    if flags.contains(.maskShift) { result += "⇧" }
    if flags.contains(.maskCommand) { result += "⌘" }
    if flags.contains(.maskSecondaryFn) { result += "fn" }
    return result
}

public func modifierHotkeyName(primary: HotkeyChoice,
                                requiredModifiers: CGEventFlags) -> String {
    var parts: [String] = []
    if requiredModifiers.contains(.maskControl) { parts.append("Control") }
    if requiredModifiers.contains(.maskAlternate) { parts.append("Option") }
    if requiredModifiers.contains(.maskShift) { parts.append("Shift") }
    if requiredModifiers.contains(.maskCommand) { parts.append("Command") }
    if requiredModifiers.contains(.maskSecondaryFn) { parts.append("Fn") }
    parts.append(primary.name)
    return parts.joined(separator: " + ")
}

public func recordableHotkeyChoice(forKeycode keycode: CGKeyCode,
                            modifiers: CGEventFlags = []) -> HotkeyChoice? {
    let normalizedModifiers = modifiers.intersection(HOTKEY_SHORTCUT_MODIFIER_MASK)
    if let choice = MODIFIER_HOTKEY_CHOICES.first(where: { $0.keycode == keycode }) {
        let requiredModifiers = choice.modifierFlag.map {
            normalizedModifiers.subtracting($0)
        } ?? normalizedModifiers
        return HotkeyChoice(name: modifierHotkeyName(primary: choice,
                                                     requiredModifiers: requiredModifiers),
                            keycode: choice.keycode,
                            isModifier: true,
                            modifierFlag: choice.modifierFlag,
                            requiredModifiers: requiredModifiers)
    }
    guard keycode <= 255, keycode != ESCAPE_KEYCODE else { return nil }
    let name = hotkeyModifierSymbols(normalizedModifiers) + hotkeyKeyName(for: keycode)
    return HotkeyChoice(name: name,
                        keycode: keycode,
                        isModifier: false,
                        modifierFlag: nil,
                        requiredModifiers: normalizedModifiers)
}

public func hotkeyChoice(forKeycode keycode: CGKeyCode,
                  modifiers: CGEventFlags = []) -> HotkeyChoice {
    recordableHotkeyChoice(forKeycode: keycode, modifiers: modifiers)
        ?? HOTKEY_CHOICES.first(where: { $0.keycode == DEFAULT_HOTKEY_KEYCODE })!
}

public func normalizedHotkeyKeycode(storedValue value: Any?) -> CGKeyCode? {
    let raw: Int?
    if let number = value as? NSNumber {
        raw = number.intValue
    } else if let string = value as? String {
        raw = Int(string.trimmingCharacters(in: .whitespacesAndNewlines))
    } else {
        raw = nil
    }

    guard let raw,
          raw >= 0,
          raw <= Int(CGKeyCode.max),
          recordableHotkeyChoice(forKeycode: CGKeyCode(raw)) != nil else {
        return nil
    }
    return CGKeyCode(raw)
}

public enum TriggerMode: String, Sendable { case hold, toggle }

public let DEFAULT_PASTE_LAST_HOTKEY_KEYCODE: CGKeyCode = 9 // V
// ⌃⌥V: no Command, so it never overlaps the default Right Command dictation key.
public let DEFAULT_PASTE_LAST_HOTKEY_MODIFIERS: CGEventFlags = [.maskControl, .maskAlternate]
// Right Option is a modifier so it doesn't fire keyDown — we watch
// flagsChanged and diff the .option flag.

public struct HotkeyEventSnapshot: Sendable {
    public init(typeRawValue: UInt32, keycode: CGKeyCode, flagsRawValue: UInt64, isAutoRepeat: Bool) {
        self.typeRawValue = typeRawValue
        self.keycode = keycode
        self.flagsRawValue = flagsRawValue
        self.isAutoRepeat = isAutoRepeat
    }

    public let typeRawValue: UInt32
    public let keycode: CGKeyCode
    public let flagsRawValue: UInt64
    public let isAutoRepeat: Bool

    public var flags: CGEventFlags {
        CGEventFlags(rawValue: flagsRawValue)
    }
}

public enum HotkeyTransitionAction: Equatable, Sendable {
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

public struct HotkeyTransitionResult: Equatable, Sendable {
    public init(suppress: Bool, actions: [HotkeyTransitionAction]) {
        self.suppress = suppress
        self.actions = actions
    }

    public let suppress: Bool
    public let actions: [HotkeyTransitionAction]

    public static let pass = HotkeyTransitionResult(suppress: false, actions: [])
    public static let suppressOnly = HotkeyTransitionResult(suppress: true, actions: [])
}

public struct RepeatedTriggerGate {
    public init() {}

    private var lastAcceptedAt: TimeInterval?

    public mutating func accept(at now: TimeInterval, minimumInterval: TimeInterval) -> Bool {
        if let lastAcceptedAt,
           now >= lastAcceptedAt,
           now - lastAcceptedAt < minimumInterval {
            return false
        }
        lastAcceptedAt = now
        return true
    }
}

public enum HotkeyShortcutEdge: Equatable, Sendable {
    case press
    case release
    case suppress
    case pass
}

public struct HotkeyShortcutResult: Equatable, Sendable {
    public init(edge: HotkeyShortcutEdge, suppress: Bool) {
        self.edge = edge
        self.suppress = suppress
    }

    public let edge: HotkeyShortcutEdge
    public let suppress: Bool

    public static let pass = HotkeyShortcutResult(edge: .pass, suppress: false)
    public static let suppressOnly = HotkeyShortcutResult(edge: .suppress, suppress: true)

    public static func press(suppress: Bool) -> HotkeyShortcutResult {
        HotkeyShortcutResult(edge: .press, suppress: suppress)
    }

    public static func release(suppress: Bool) -> HotkeyShortcutResult {
        HotkeyShortcutResult(edge: .release, suppress: suppress)
    }
}

public struct HotkeyShortcutState {
    public init() {}

    private var primaryModifierDown = false
    private var shortcutDown = false

    public var isEngaged: Bool { primaryModifierDown || shortcutDown }

    public mutating func reset() {
        primaryModifierDown = false
        shortcutDown = false
    }

    public mutating func consume(_ event: HotkeyEventSnapshot,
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

public struct HotkeyTransitionState {
    public init() {}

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

    public mutating func resetAll() {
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

    public mutating func resetToggleState() {
        toggleActive = false
    }

    /// Forget which keys are held. Used after macOS disabled the event tap
    /// (timeout or user input): key-up events delivered while it was off are lost,
    /// so the tracked "down" states can no longer be trusted. Toggle state stays.
    public mutating func resetKeyTracking() {
        let toggle = toggleActive
        resetAll()
        toggleActive = toggle
    }

    /// `canStartRecording` mirrors the app-side guard on handlePress
    /// (ready, not recording, not busy, not terminating). Toggle mode
    /// consults it before flipping state — see the `.toggle` case.
    /// Defaults to true so hold-mode behaviour and existing callers
    /// are unchanged.
    public mutating func transition(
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

public func hotkeysConflict(_ lhs: HotkeyChoice, _ rhs: HotkeyChoice) -> Bool {
    lhs.keycode == rhs.keycode && lhs.requiredModifiers == rhs.requiredModifiers
}

public func hotkeyIsModifierPrefix(_ prefix: HotkeyChoice,
                                    of shortcut: HotkeyChoice) -> Bool {
    guard prefix.isModifier,
          prefix.requiredModifiers.isEmpty,
          let prefixMask = prefix.modifierFlag else { return false }
    if shortcut.isModifier {
        return shortcut.requiredModifiers.contains(prefixMask)
    }
    return shortcut.requiredModifiers.contains(prefixMask)
}
