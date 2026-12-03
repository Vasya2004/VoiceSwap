import CoreGraphics
import Foundation
import MolvyCore

/// The press/release state machine behind the global dictation key.
public func runHotkeyChecks() throws {
    func expect<T: Equatable>(_ actual: T, _ expected: T, _ message: String) throws {
        if actual != expected { throw CheckFailure.failed("\(message): got \(actual), expected \(expected)") }
    }
    func event(_ type: CGEventType, _ keycode: CGKeyCode, _ flags: CGEventFlags = [],
               repeat isAutoRepeat: Bool = false) -> HotkeyEventSnapshot {
        HotkeyEventSnapshot(typeRawValue: type.rawValue, keycode: keycode,
                            flagsRawValue: flags.rawValue, isAutoRepeat: isAutoRepeat)
    }
    let rightCommand = hotkeyChoice(forKeycode: RIGHT_COMMAND_KEYCODE)
    let press = HotkeyTransitionResult(suppress: true, actions: [.press])
    let release = HotkeyTransitionResult(suppress: true, actions: [.release])

    // Hold mode: modifier down starts, modifier up stops.
    var hold = HotkeyTransitionState()
    try expect(hold.transition(for: event(.flagsChanged, RIGHT_COMMAND_KEYCODE, .maskCommand),
                               hotkey: rightCommand, triggerMode: .hold, isRecording: false),
               press, "Hold: Right Command down presses")
    try expect(hold.transition(for: event(.flagsChanged, RIGHT_COMMAND_KEYCODE),
                               hotkey: rightCommand, triggerMode: .hold, isRecording: true),
               release, "Hold: Right Command up releases")
    try expect(hold.transition(for: event(.flagsChanged, LEFT_COMMAND_KEYCODE, .maskCommand),
                               hotkey: rightCommand, triggerMode: .hold, isRecording: false),
               .pass, "Left Command is not the dictation key")

    // Toggle mode: first press starts, second press stops; key-ups do nothing.
    var toggle = HotkeyTransitionState()
    let f5 = hotkeyChoice(forKeycode: 96)
    try expect(toggle.transition(for: event(.keyDown, 96), hotkey: f5, triggerMode: .toggle, isRecording: false).actions,
               [.press], "Toggle: first press starts")
    try expect(toggle.transition(for: event(.keyUp, 96), hotkey: f5, triggerMode: .toggle, isRecording: true).actions,
               [], "Toggle: key-up does not stop")
    try expect(toggle.transition(for: event(.keyDown, 96), hotkey: f5, triggerMode: .toggle, isRecording: true).actions,
               [.release], "Toggle: second press stops")
    _ = toggle.transition(for: event(.keyUp, 96), hotkey: f5, triggerMode: .toggle, isRecording: false)
    try expect(toggle.transition(for: event(.keyDown, 96), hotkey: f5, triggerMode: .toggle, isRecording: false,
                                 canStartRecording: false).actions,
               [.rejectedBusyPress], "Toggle: a press while busy is rejected, not queued")
    _ = toggle.transition(for: event(.keyUp, 96), hotkey: f5, triggerMode: .toggle, isRecording: false)
    try expect(toggle.transition(for: event(.keyDown, 96), hotkey: f5, triggerMode: .toggle, isRecording: false).actions,
               [.press], "Toggle: a rejected press does not flip the toggle")

    // Auto-repeat never re-triggers.
    var repeated = HotkeyTransitionState()
    _ = repeated.transition(for: event(.keyDown, 96), hotkey: f5, triggerMode: .hold, isRecording: false)
    try expect(repeated.transition(for: event(.keyDown, 96, repeat: true), hotkey: f5, triggerMode: .hold,
                                   isRecording: true).actions,
               [], "Auto-repeat does not press again")

    // Escape cancels a recording.
    var escape = HotkeyTransitionState()
    try expect(escape.transition(for: event(.keyDown, ESCAPE_KEYCODE), hotkey: rightCommand,
                                 triggerMode: .hold, isRecording: true).actions,
               [.cancel], "Escape cancels while recording")
    var idleEscape = HotkeyTransitionState()
    try expect(idleEscape.transition(for: event(.keyDown, ESCAPE_KEYCODE), hotkey: rightCommand,
                                     triggerMode: .hold, isRecording: false),
               .pass, "Escape passes through when idle")

    // After macOS disabled the tap, held-key tracking is forgotten but toggle state survives.
    var tapReset = HotkeyTransitionState()
    _ = tapReset.transition(for: event(.keyDown, 96), hotkey: f5, triggerMode: .toggle, isRecording: false)
    tapReset.resetKeyTracking()
    try expect(tapReset.transition(for: event(.keyDown, 96), hotkey: f5, triggerMode: .toggle, isRecording: true).actions,
               [.release], "Toggle survives a tap reset, so the next press stops")

    // Shortcut model.
    let chord = hotkeyChoice(forKeycode: 40, modifiers: [.maskCommand, .maskShift, .maskAlphaShift])
    try expect(chord.requiredModifiers, [.maskCommand, .maskShift], "Caps Lock is not part of a shortcut")
    try expect(chord.name, "⇧⌘K", "Shortcut names use modifier symbols")
    try expect(recordableHotkeyChoice(forKeycode: ESCAPE_KEYCODE) == nil, true, "Escape cannot be a shortcut")
    try expect(hotkeysConflict(hotkeyChoice(forKeycode: 96), hotkeyChoice(forKeycode: 96)), true,
               "The same key twice conflicts")
    try expect(hotkeyIsModifierPrefix(rightCommand,
                                      of: hotkeyChoice(forKeycode: 9, modifiers: [.maskCommand])), true,
               "Right Command is a prefix of a Command shortcut")
}
