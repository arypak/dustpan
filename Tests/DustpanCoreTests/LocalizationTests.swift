import Foundation
import Testing
@testable import DustpanCore

@Suite("Localization")
struct LocalizationTests {
    /// The package root, found from this file's location.
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every Swift source file except the translation tables.
    static let sources: [String] = {
        let folder = root.appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && !$0.pathComponents.contains("Translations") } ?? []
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
    }()

    static func literals(_ pattern: String) -> Set<String> {
        let regex = try! NSRegularExpression(pattern: pattern)
        var found = Set<String>()
        for source in sources {
            for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                guard let range = Range(match.range(at: 1), in: source) else { continue }
                found.insert(source[range].replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\"))
            }
        }
        return found
    }

    /// String literals passed to `L(…)`, `model.L(…)` and `Localization.format(…)`.
    static let textKeys = literals(#"(?<![A-Za-z0-9_])(?:L|Localization\.format)\(\s*"((?:[^"\\]|\\.)*)""#)

    /// Counted texts, `L(n, one: "…", other: "…")`, are translated under their `other` form.
    static let countedKeys = literals(#"(?<![A-Za-z0-9_])other:\s*"((?:[^"\\]|\\.)*)""#)

    static var ruleTexts: [String] {
        Catalog.rules.flatMap { rule in
            [rule.englishName, rule.englishSummary, rule.englishAftermath, rule.englishNote, rule.cleanup.englishSteps].compactMap { $0 }
        }
    }

    static var keys: Set<String> { textKeys.union(countedKeys).union(ruleTexts) }

    static let translated = Language.allCases.filter { $0 != .english }

    static func table(_ language: Language) -> [String: String] { Translations.table(for: language) ?? [:] }

    static func placeholders(_ text: String) -> Int {
        let regex = try! NSRegularExpression(pattern: #"%(?:\d+\$)?@"#)
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    @Test("Counted texts are only ever asked for with their count")
    func countedTextsStayCounted() {
        // L("%@ items", "5") would hand a Russian "%@ объект|%@ объекта|%@ объектов" one value for three slots.
        let misused = Self.textKeys.intersection(Self.countedKeys).sorted()
        #expect(misused.isEmpty, "Use L(n, one:, other:) for: \(misused)")
    }

    @Test("A translation that asks for more values than it gets shows the English instead of crashing")
    func missingValues() {
        #expect(Localization.placeholders(in: "%@ of %@") == 2)
        #expect(Localization.placeholders(in: "%2$@ · %1$@") == 2)
        #expect(Localization.fill("%@ объект|%@ объекта", english: "%@ items", ["5"]) == "5 items")
        #expect(Localization.fill("%@ öğe", english: "%@ items", ["5"]) == "5 öğe")
    }

    @Test("The sources actually call L()")
    func scannerWorks() {
        #expect(Self.textKeys.count > 100)
        #expect(Self.textKeys.contains("Move to Trash…"))
        #expect(Self.countedKeys.contains("%@ items"))
        #expect(!Self.textKeys.contains("%@ item"))
    }

    @Test("Every text on screen is translated", arguments: translated)
    func noMissingTranslations(_ language: Language) {
        let missing = Self.keys.subtracting(Self.table(language).keys).sorted()
        #expect(missing.isEmpty, "Missing \(language.rawValue) for: \(missing)")
    }

    @Test("Tables hold no translations nothing uses", arguments: translated)
    func noUnusedTranslations(_ language: Language) {
        let everything = Self.sources.joined(separator: "\n")
        let unused = Self.table(language).keys.filter { key in
            let literal = "\"" + key.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
            return !everything.contains(literal)
        }
        #expect(unused.isEmpty, "Unused \(language.rawValue) translations: \(unused.sorted())")
    }

    @Test("Translations keep their placeholders, and counted texts their forms", arguments: translated)
    func placeholders(_ language: Language) {
        for (key, value) in Self.table(language) {
            if Self.countedKeys.contains(key) {
                let forms = value.components(separatedBy: "|")
                #expect(forms.count == 1 || forms.count == language.pluralForms,
                        "\(language.rawValue): \(key) has \(forms.count) forms, not \(language.pluralForms)")
                for form in forms {
                    #expect(Self.placeholders(form) == Self.placeholders(key), "\(language.rawValue): \(key) → \(form)")
                }
            } else {
                #expect(Self.placeholders(value) == Self.placeholders(key), "\(language.rawValue): \(key) → \(value)")
                #expect(!value.contains("|"), "\(language.rawValue): \(key) → \(value) splits like a counted text")
            }
        }
    }

    @Test("Sizes read the way macOS writes them in each language", arguments: Language.allCases)
    func sizes(_ language: Language) {
        for bytes: Int64 in [1, 512, 2_500_000, 11_400_000_000] {
            let macOS = bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(language.locale))
            #expect(Format.bytes(bytes, language: language) == macOS)
        }
    }

    @Test("Turkish numbers, dates and capitals")
    func turkishFormatting() {
        let now = Date()
        #expect(Format.bytes(11_400_000_000, language: .turkish) == "11,4 GB")
        #expect(Format.bytes(512, language: .turkish) == "512 bayt")
        #expect(Format.relative(now.addingTimeInterval(-86_400 * 21), now: now, language: .turkish) == "3 hafta önce")
        #expect(Format.decimal(5.94, language: .turkish) == "5,9")
        #expect(Localization.uppercased("İncele", in: .turkish) == "İNCELE")
        #expect(Localization.uppercased("Güvenli", in: .turkish) == "GÜVENLİ")
        #expect(Localization.lowercased("İncele", in: .turkish) == "incele")
        #expect(Localization.format("Move %@ to the Trash?", ["2 GB"], in: .turkish) == "2 GB Çöp Sepetine taşınsın mı?")
        #expect(Localization.plural(5, one: "%@ item", other: "%@ items", in: .turkish) == "5 öğe")
    }

    @Test("Counted texts take the form the number needs")
    func plurals() {
        #expect(Localization.plural(1, one: "%@ item", other: "%@ items", in: .english) == "1 item")
        #expect(Localization.plural(0, one: "%@ item", other: "%@ items", in: .english) == "0 items")
        #expect(Localization.plural(1234, one: "%@ item", other: "%@ items", in: .english) == "1,234 items")
        // Russian: 1, 21 and 101 take the first form, 2–4 and 22–24 the second, the rest the third.
        #expect([1, 2, 4, 5, 11, 12, 14, 21, 22, 25, 101, 111, 112].map(Language.russian.pluralForm(for:))
                == [0, 1, 1, 2, 2, 2, 2, 0, 1, 2, 0, 2, 2])
        #expect(Language.french.pluralForm(for: 0) == 0)
        #expect(Language.english.pluralForm(for: 0) == 1)
        #expect(Language.japanese.pluralForm(for: 7) == 0)
        func items(_ count: Int, _ language: Language) -> String {
            Localization.plural(count, one: "%@ item", other: "%@ items", in: language)
        }
        #expect([1, 22, 25].map { items($0, .russian) } == ["1 объект", "22 объекта", "25 объектов"])
        #expect(items(1234, .german) == "1.234 Objekte")
        #expect(items(0, .french) == "0 élément")
        #expect(items(3, .japanese) == "3 項目")
    }

    @Test("Picks the first preferred language Dustpan speaks")
    func languageMatching() {
        #expect(Language.matching(["tr-TR", "en-US"]) == .turkish)
        #expect(Language.matching(["nl-NL", "de-DE"]) == .german)
        #expect(Language.matching(["zh-Hans-CN"]) == .chinese)
        #expect(Language.matching(["zh-Hant-TW", "ja-JP"]) == .japanese)
        #expect(Language.matching(["pt-PT"]) == .portuguese)
        #expect(Language.matching(["nl-NL", "sv-SE"]) == nil)
        #expect(Language(code: "PT_br") == .portuguese)
        #expect(Language(code: "es-419") == .spanish)
    }
}
