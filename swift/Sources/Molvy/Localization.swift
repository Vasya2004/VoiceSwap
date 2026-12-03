import MolvyCore
import Foundation

enum InterfaceLanguage: String, CaseIterable {
    case russian = "ru"
    case english = "en"

    /// Russian when the user's first preferred language is Russian (or a close relative
    /// they are likely to read), English otherwise.
    static var systemDefault: InterfaceLanguage {
        let code = Locale.preferredLanguages.first.map { Locale(identifier: $0).language.languageCode?.identifier ?? "" } ?? ""
        return ["ru", "uk", "be", "kk"].contains(code) ? .russian : .english
    }
}

func localizedText(_ russian: String,
                   _ english: String,
                   language: InterfaceLanguage) -> String {
    language == .russian ? russian : english
}

/// Russian or English text in the current interface language. For agent UI (menu,
/// alerts) built outside a view that already knows its language.
func L(_ russian: String, _ english: String) -> String {
    localizedText(russian, english, language: Settings.shared.interfaceLanguage)
}

/// The speech language as the user reads it ("Русский", "English", "Detect automatically").
func dictationLanguageDisplayName(_ value: DictationLanguage, language: InterfaceLanguage) -> String {
    guard value != .auto else {
        return localizedText("Определять автоматически", "Detect automatically", language: language)
    }
    let locale = Locale(identifier: language == .russian ? "ru" : "en")
    let name = locale.localizedString(forLanguageCode: value.rawValue) ?? value.rawValue
    return name.prefix(1).uppercased() + name.dropFirst()
}

/// Commands the control panel sends to the running agent (DistributedNotification object).
/// Each one only opens UI in the agent (a save panel, a confirmation), never acts silently.
enum AgentCommand: String {
    case saveDiagnostics = "save-diagnostics"
    case copyDiagnostics = "copy-diagnostics"
    case resetSpeechModelCache = "reset-model-cache"
    case importCorrections = "import-corrections"
    case exportCorrections = "export-corrections"
    case setUpCorrectionsSync = "set-up-corrections-sync"
    case stopCorrectionsSync = "stop-corrections-sync"
    case transcribeAudioFiles = "transcribe-audio-files"
}

let AGENT_COMMAND_NOTIFICATION = Notification.Name("app.molvy.mac.agent-command")
