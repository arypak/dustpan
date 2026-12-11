import Foundation
import os

/// The languages Dustpan speaks. English is the source; every other language is a table in
/// `Translations`, keyed by the English text.
public enum Language: String, CaseIterable, Sendable, Identifiable {
    case english = "en"
    case german = "de"
    case spanish = "es"
    case french = "fr"
    case italian = "it"
    case portuguese = "pt-BR"
    case turkish = "tr"
    case russian = "ru"
    case japanese = "ja"
    case chinese = "zh-Hans"
    case korean = "ko"

    public var id: String { rawValue }

    /// The language's name in that language, for pickers.
    public var nativeName: String {
        switch self {
        case .english: "English"
        case .german: "Deutsch"
        case .spanish: "Español"
        case .french: "Français"
        case .italian: "Italiano"
        case .portuguese: "Português (Brasil)"
        case .turkish: "Türkçe"
        case .russian: "Русский"
        case .japanese: "日本語"
        case .chinese: "简体中文"
        case .korean: "한국어"
        }
    }

    public var locale: Locale { Locale(identifier: rawValue) }

    /// The language a code such as `de`, `tr-TR`, `pt_PT` or `zh-Hans-CN` asks for.
    /// Traditional Chinese matches nothing: Simplified would be the wrong script.
    public init?(code: String) {
        let parts = code.replacingOccurrences(of: "_", with: "-").lowercased().split(separator: "-").map(String.init)
        guard let base = parts.first else { return nil }
        switch base {
        case "zh":
            if parts.dropFirst().contains(where: { ["hant", "tw", "hk", "mo"].contains($0) }) { return nil }
            self = .chinese
        case "pt":
            self = .portuguese
        default:
            guard let language = Language(rawValue: base) else { return nil }
            self = language
        }
    }

    /// The first of the user's preferred languages that Dustpan speaks, else English.
    public static var system: Language {
        // Read the global setting: an app-level override would otherwise hide what "system" means.
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
        return matching(global ?? Locale.preferredLanguages) ?? .english
    }

    /// The first language in `codes` that Dustpan speaks.
    public static func matching(_ codes: [String]) -> Language? {
        codes.lazy.compactMap(Language.init(code:)).first
    }

    /// How many forms a counted text has in this language: CLDR's plural categories for whole numbers.
    public var pluralForms: Int {
        switch self {
        case .japanese, .chinese, .korean: 1
        case .russian: 3
        default: 2
        }
    }

    /// Which form `count` takes, as an index into a translation's `|`-separated forms.
    public func pluralForm(for count: Int) -> Int {
        let n = abs(count)
        switch self {
        case .japanese, .chinese, .korean:
            return 0
        case .french, .portuguese:
            return n <= 1 ? 0 : 1
        case .russian:
            if n % 10 == 1 && n % 100 != 11 { return 0 }
            if (2...4).contains(n % 10) && !(12...14).contains(n % 100) { return 1 }
            return 2
        default:
            return n == 1 ? 0 : 1
        }
    }

    /// What people type at a [y/N] prompt to say yes, besides y and yes.
    public var yesWords: [String] {
        switch self {
        case .english: []
        case .german: ["j", "ja"]
        case .spanish: ["s", "si", "sí"]
        case .french: ["o", "oui"]
        case .italian: ["s", "si", "sì"]
        case .portuguese: ["s", "sim"]
        case .turkish: ["e", "evet"]
        case .russian: ["д", "да"]
        case .japanese: ["はい"]
        case .chinese: ["是", "好"]
        case .korean: ["예", "네"]
        }
    }
}

public enum Localization {
    private static let current = OSAllocatedUnfairLock(initialState: Language.system)

    /// The language `L(_:)` translates into. Set once at launch, or when the user picks another one.
    public static var language: Language {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }

    /// `key` in `language`. Falls back to the English key when a translation is missing.
    public static func translate(_ key: String, to language: Language = language) -> String {
        Translations.table(for: language)?[key] ?? key
    }

    /// Upper-cases with the language's rules, so Turkish "incele" becomes "İNCELE" and not "INCELE".
    public static func uppercased(_ text: String, in language: Language = language) -> String {
        text.uppercased(with: language.locale)
    }

    public static func lowercased(_ text: String, in language: Language = language) -> String {
        text.lowercased(with: language.locale)
    }

    /// Translates `key` and fills its `%@` placeholders.
    public static func format(_ key: String, _ arguments: [String], in language: Language = language) -> String {
        fill(translate(key, to: language), english: key, arguments)
    }

    /// Translates a text about `count` things, then fills in the count and `arguments`, in that order.
    /// `one` and `other` are the English forms. A translation is keyed by `other` and holds the
    /// language's forms separated by `|`, or a single form when they read the same.
    public static func plural(
        _ count: Int, one: String, other: String, _ arguments: [String] = [], in language: Language = language
    ) -> String {
        var template = count == 1 ? one : other
        if let translated = Translations.table(for: language)?[other] {
            let forms = translated.components(separatedBy: "|")
            template = forms[min(language.pluralForm(for: count), forms.count - 1)]
        }
        let number = count.formatted(.number.locale(language.locale))
        return fill(template, english: count == 1 ? one : other, [number] + arguments)
    }

    /// `String(format:)` reads past the values it's given when a format asks for more of them, so a
    /// translation that does falls back to the English text instead of crashing.
    static func fill(_ format: String, english: String, _ arguments: [String]) -> String {
        let safe = placeholders(in: format) <= arguments.count ? format : english
        return String(format: safe, arguments: arguments.map { $0 as CVarArg })
    }

    /// How many values a format reads: its `%@`s, or the highest `%N$@`.
    static func placeholders(in format: String) -> Int {
        var sequential = 0
        var highest = 0
        let pattern = /%(?:(\d+)\$)?@/
        for match in format.matches(of: pattern) {
            if let position = match.output.1.flatMap({ Int($0) }) {
                highest = max(highest, position)
            } else {
                sequential += 1
            }
        }
        return max(sequential, highest)
    }
}

/// Translates English UI text into the current language.
public func L(_ key: String) -> String {
    Localization.translate(key)
}

/// Translates a format string whose placeholders are all `%@` (or positional `%1$@`), then fills them in.
public func L(_ key: String, _ arguments: String...) -> String {
    Localization.format(key, arguments)
}

/// A text about `count` things in the form the language uses for that number, with the count
/// as its first placeholder: `L(n, one: "%@ item", other: "%@ items")`.
public func L(_ count: Int, one: String, other: String, _ arguments: String...) -> String {
    Localization.plural(count, one: one, other: other, arguments)
}
