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
