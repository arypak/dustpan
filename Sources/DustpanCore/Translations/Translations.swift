// Everything Dustpan says, in every language but English: one table per language, in this folder.
//
// Keys are the English text exactly as written in the code. Keep the placeholders (%@, or %1$@ to
// change their order) in the same number. Counted texts, written in code as
// `L(n, one: "%@ item", other: "%@ items")`, are keyed by their `other` form and hold the language's
// forms separated by `|`, as `Language.pluralForm(for:)` numbers them: "%@ элемент|%@ элемента|%@ элементов".
// A single form is enough where they read the same.
//
// `swift test` fails when a key is missing, unused, loses a placeholder or has the wrong number of forms.

enum Translations {
    static func table(for language: Language) -> [String: String]? {
        switch language {
        case .english: nil
        case .german: german
        case .spanish: spanish
        case .french: french
        case .italian: italian
        case .portuguese: portuguese
        case .turkish: turkish
        case .russian: russian
        case .japanese: japanese
        case .chinese: chinese
        case .korean: korean
        }
    }
}
