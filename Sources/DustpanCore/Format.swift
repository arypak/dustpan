import Foundation

/// Formatting that follows Dustpan's language setting rather than the process locale,
/// so the CLI, the app and the README read the same.
public enum Format {
    private static let units: [ByteCountFormatStyle.Units] = [.kb, .mb, .gb, .tb, .pb]

    /// Decimal units, like Finder and System Settings: 1 GB = 1,000,000,000 bytes. The unit, the
    /// spacing and the decimal sign are the ones macOS uses for the language: 11.4 GB, 11,4 Go, 11.4GB.
    public static func bytes(_ count: Int64, language: Language = Localization.language) -> String {
        let locale = language.locale
        guard count >= 1000 else {
            return count.formatted(.byteCount(style: .file, allowedUnits: .bytes, spellsOutZero: false).locale(locale))
        }
        var value = Double(count)
        var unit = -1
        // 999.6 MB would print as "1000 MB", so step up a unit before rounding gets there.
        while value >= 999.5 && unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let number = value.formatted(.number.precision(.fractionLength(value >= 99.95 ? 0 : 1)).grouping(.never).locale(locale))
        // How macOS writes 2 of this unit in the language, with our number in place of the 2.
        let sample = Int64(2 * pow(1000, Double(unit + 1)))
            .formatted(.byteCount(style: .file, allowedUnits: units[unit]).locale(locale))
        return sample.replacingOccurrences(of: "2", with: number)
    }

    /// "today", "yesterday", "5 days ago", "3 weeks ago", "4 months ago", "1 year ago", in the language.
    public static func relative(_ date: Date, now: Date = Date(), language: Language = Localization.language) -> String {
        let days = Int(now.timeIntervalSince(date) / 86_400)
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.locale
        formatter.formattingContext = .middleOfSentence
        var ago = DateComponents()
        switch days {
        case ..<2:
            // A date a little in the future counts as today.
            formatter.dateTimeStyle = .named
            ago.day = -max(0, days)
        case 2..<14: ago.day = -days
        case 14..<60: ago.weekOfMonth = -(days / 7)
        case 60..<365: ago.month = -(days / 30)
        default: ago.year = -(days / 365)
        }
        return formatter.localizedString(from: ago)
    }

    /// A number with one decimal, such as seconds: 5.9 or 5,9.
    public static func decimal(_ value: Double, language: Language = Localization.language) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(language.locale))
    }

    /// `/Users/you/Library/Caches` → `~/Library/Caches`
    public static func path(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let path = url.path
        let homePath = home.path
        if path == homePath { return "~" }
        if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
        return path
    }
}
