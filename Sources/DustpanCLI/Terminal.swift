import Darwin
import DustpanCore
import Foundation

/// ANSI styling that switches itself off for pipes, files and `NO_COLOR`.
enum Style {
    nonisolated(unsafe) static var enabled = isatty(STDOUT_FILENO) == 1 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil

    static func wrap(_ text: String, _ code: String) -> String {
        enabled ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text
    }

    static func bold(_ text: String) -> String { wrap(text, "1") }
    static func dim(_ text: String) -> String { wrap(text, "2") }
    static func green(_ text: String) -> String { wrap(text, "32") }
    static func yellow(_ text: String) -> String { wrap(text, "33") }
    static func magenta(_ text: String) -> String { wrap(text, "35") }
    static func cyan(_ text: String) -> String { wrap(text, "36") }
    static func red(_ text: String) -> String { wrap(text, "31") }

    static func safety(_ safety: Safety, _ text: String) -> String {
        switch safety {
        case .safe: green(text)
        case .caution: yellow(text)
        case .review: magenta(text)
        }
    }
}

/// Padding that ignores ANSI codes and counts characters the way a terminal draws them.
extension String {
    var visibleWidth: Int {
        var width = 0
        var inEscape = false
        for scalar in unicodeScalars {
            if scalar == "\u{1B}" { inEscape = true; continue }
            if inEscape { if scalar == "m" { inEscape = false }; continue }
            width += scalar.terminalWidth
        }
        return width
    }

    func padded(to width: Int) -> String {
        self + String(repeating: " ", count: max(0, width - visibleWidth))
    }

    func leftPadded(to width: Int) -> String {
        String(repeating: " ", count: max(0, width - visibleWidth)) + self
    }

    func truncated(to width: Int) -> String {
        guard visibleWidth > width else { return self }
        var kept = ""
        var used = 0
        for character in self {
            let columns = String(character).visibleWidth
            if used + columns > width - 1 { break }
            kept.append(character)
            used += columns
        }
        return kept + "…"
    }
}

extension Unicode.Scalar {
    /// Columns a terminal gives this character: two for Chinese, Japanese and Korean, none for marks
    /// that sit on the character before them.
    var terminalWidth: Int {
        switch properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return 0
        default: break
        }
        switch value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }
}

/// A one-line progress indicator on stderr, so stdout stays clean for pipes.
final class ProgressLine: @unchecked Sendable {
    private let enabled = isatty(STDERR_FILENO) == 1
    private let lock = NSLock()
    private var lastDraw = Date.distantPast
    private let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
    private var frame = 0

    func update(_ progress: ScanProgress) {
        guard enabled else { return }
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        guard now.timeIntervalSince(lastDraw) > 0.08 || progress.completed == progress.total else { return }
        lastDraw = now
        frame = (frame + 1) % frames.count
        let count = progress.total > 0 ? " \(progress.completed)/\(progress.total)" : ""
        let line = " \(frames[frame]) \(L("Scanning"))\(count)  \(progress.current)".truncated(to: 72)
        FileHandle.standardError.write(Data("\r\u{1B}[2K\(Style.dim(line))".utf8))
    }

    func clear() {
        guard enabled else { return }
        FileHandle.standardError.write(Data("\r\u{1B}[2K".utf8))
    }
}

func printError(_ message: String) {
    fflush(stdout) // keep the order right when both streams go to the same place
    FileHandle.standardError.write(Data((Style.red(L("error:") + " ") + message + "\n").utf8))
}

func diskBar(_ fraction: Double, width: Int = 32) -> String {
    let filled = Int((fraction * Double(width)).rounded())
    let bar = String(repeating: "█", count: filled) + String(repeating: "░", count: max(0, width - filled))
    let colored = fraction > 0.9 ? Style.red(bar) : fraction > 0.75 ? Style.yellow(bar) : Style.cyan(bar)
    return colored
}
