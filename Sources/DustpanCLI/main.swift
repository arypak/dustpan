import AppKit
import DustpanCore
import Foundation

func usage() -> String {
    // Commands and flags stay as they are typed; what they do is translated.
    typealias Line = (left: String, right: String)
    let commands: [Line] = [
        ("dustpan [scan]", L("Show what's taking space (the default)")),
        ("dustpan clean <\(L("id"))>... [\(L("flags"))]", L("Move what those rules found to the Trash")),
        ("dustpan rules", L("List every rule Dustpan knows")),
        ("dustpan help | --version", ""),
    ]
    let sections: [(title: String, lines: [Line])] = [
        (L("SCAN"), [
            ("--all", L("List every item inside each finding, risky ones included")),
            ("--json", L("Machine-readable output")),
            ("--roots <\(L("dir")),\(L("dir"))>", L("Where to look for build folders like node_modules")
                + "\n" + L("(default: %@)", "~/Desktop, ~/Documents, ~/Developer, ~/Code…")),
        ]),
        (L("CLEAN"), [
            ("--safe", L("Everything marked SAFE")),
            ("--older-than <\(L("days"))>", L("Only items untouched for this many days")),
            ("--dry-run", L("Show what would move, move nothing")),
            ("-y, --yes", L("Don't ask for confirmation")),
        ]),
        (L("RULES"), [
            ("--markdown", L("Print the rules as a Markdown table")),
        ]),
        (L("EVERYWHERE"), [
            ("--lang <\(L("code"))>", L("Language (default: your system's)")
                + "\n" + Language.allCases.map(\.rawValue).joined(separator: ", ")),
            ("--no-color", L("Plain text, no colours")),
        ]),
    ]

    func block(_ lines: [Line], width: Int) -> [String] {
        lines.flatMap { line -> [String] in
            let notes = line.right.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let first = notes[0].isEmpty ? line.left : line.left.padded(to: width) + notes[0]
            return ["  " + first] + notes.dropFirst().map { "  " + String(repeating: " ", count: width) + $0 }
        }
    }

    let commandWidth = (commands.map(\.left.visibleWidth).max() ?? 0) + 2
    let flagWidth = (sections.flatMap(\.lines).map(\.left.visibleWidth).max() ?? 0) + 3
    var text = [Style.bold("dustpan") + " " + Dustpan.version + ": " + L("see what's filling your Mac, then sweep it into the Trash."), ""]
    text += [Style.bold(L("USAGE"))] + block(commands, width: commandWidth)
    for section in sections {
        text += ["", Style.bold(section.title)] + block(section.lines, width: flagWidth)
    }
    text += ["", L("Dustpan never deletes anything. It moves things to the Trash; you empty it when you're sure.")]
    return text.joined(separator: "\n")
}

// MARK: - Argument parsing

var arguments = Array(CommandLine.arguments.dropFirst())

@MainActor func takeFlag(_ names: String...) -> Bool {
    guard let index = arguments.firstIndex(where: names.contains) else { return false }
    arguments.remove(at: index)
    return true
}

@MainActor func takeOption(_ name: String) -> String? {
    if let index = arguments.firstIndex(where: { $0.hasPrefix(name + "=") }) {
        return String(arguments.remove(at: index).dropFirst(name.count + 1))
    }
    guard let index = arguments.firstIndex(of: name) else { return nil }
    guard index + 1 < arguments.count else {
        printError(L("%@ needs a value.", name))
        exit(64)
    }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
    return value
}

@MainActor func rejectLeftovers() {
    if let unknown = arguments.first(where: { $0.hasPrefix("-") }) {
        printError(L("unknown option %@. See dustpan help.", unknown))
        exit(64)
    }
}

func expandPath(_ path: String) -> URL {
    let expanded = (path as NSString).expandingTildeInPath
    return URL(fileURLWithPath: expanded).standardizedFileURL
}

func count(_ number: Int) -> String {
    L(number, one: "%@ item", other: "%@ items")
}

if takeFlag("--no-color") { Style.enabled = false }
if let code = takeOption("--lang") {
    guard let language = Language(code: code) else {
        printError(L("--lang takes one of: %@.", Language.allCases.map(\.rawValue).joined(separator: ", ")))
        exit(64)
    }
    Localization.language = language
}
let command = arguments.first.flatMap { $0.hasPrefix("-") ? nil : $0 } ?? "scan"
if !arguments.isEmpty && !arguments[0].hasPrefix("-") { arguments.removeFirst() }

// MARK: - Commands

switch command {
case "help", "-h", "--help":
    print(usage())
case "version":
    print(Dustpan.version)
case "scan":
    if takeFlag("-h", "--help") { print(usage()); exit(0) }
    if takeFlag("--version") { print(Dustpan.version); exit(0) }
    await runScan()
case "clean":
    await runClean()
case "rules":
    runRules()
default:
    printError(L("unknown command %@. See dustpan help.", command))
    exit(64)
}

// MARK: scan

@MainActor func runScan() async {
    let showAll = takeFlag("--all")
    let json = takeFlag("--json")
    let roots = takeOption("--roots").map { $0.split(separator: ",").map { expandPath(String($0)) } }
    let options = ScanOptions(projectRoots: roots)
    rejectLeftovers()
    if !arguments.isEmpty {
        printError(L("scan takes no arguments. Did you mean dustpan clean %@?", arguments.joined(separator: " ")))
        exit(64)
    }

    let line = ProgressLine()
    let report = await Scanner(options: options).scan { line.update($0) }
    line.clear()

    if json {
        print(JSONReport(report).encoded())
    } else {
        printReport(report, showAll: showAll, roots: options.projectRoots)
    }
}

func printReport(_ report: ScanReport, showAll: Bool, roots: [URL]) {
    let idWidth = min(24, (report.findings.map(\.rule.id.count).max() ?? 10) + 2)
    let nameWidth = 40
    let sizeWidth = 9

    print()
    if let disk = report.disk {
        var summary = L("%@ used of %@ · %@ free", Format.bytes(disk.used), Format.bytes(disk.total), Format.bytes(disk.available))
        if disk.purgeable > 1_000_000_000 { summary += " " + L("(+%@ purgeable)", Format.bytes(disk.purgeable)) }
        print(" \(Style.bold(disk.volumeName))  \(diskBar(disk.usedFraction))  \(summary)")
    }

    func row(_ finding: Finding) -> String {
        let count = finding.targets.count > 1 ? Style.dim(" (\(finding.targets.count))") : ""
        let name = finding.rule.name.truncated(to: nameWidth - 6) + count
        return "   " + Style.cyan(finding.rule.id).padded(to: idWidth) + name.padded(to: nameWidth)
            + Style.bold(Format.bytes(finding.bytes)).leftPadded(to: sizeWidth)
    }

    func items(_ finding: Finding, limit: Int) {
        // A single path with nothing more to say would only repeat the row above it.
        if finding.targets.count == 1 && finding.targets[0].detail == nil && finding.targets[0].command == nil && !showAll { return }
        let shown = showAll ? finding.targets : Array(finding.targets.prefix(limit))
        for target in shown {
            var line = "     " + target.label.truncated(to: idWidth + nameWidth - 8).padded(to: idWidth + nameWidth - 2)
                + Format.bytes(target.bytes).leftPadded(to: sizeWidth)
            if let detail = target.detail { line += "  " + detail }
            print(Style.dim(line))
            if let command = target.command { print("       " + Style.dim(L("run:") + " ") + command) }
        }
        let hidden = finding.targets.count - shown.count
        if hidden > 0 { print(Style.dim("     " + L("… and %@ more (dustpan scan --all)", String(hidden)))) }
    }

    /// Review items can be someone's apps, VMs or backups: list them only when asked.
    func itemsOrHint(_ finding: Finding, limit: Int) {
        if finding.rule.safety == .review && !showAll {
            if finding.targets.count > 1 { print(Style.dim("     " + L("Items stay hidden until you ask: dustpan scan --all"))) }
        } else {
            items(finding, limit: limit)
        }
    }

    let movable = report.findings.filter { !$0.locked && $0.isCleanable }
    for safety in Safety.allCases {
        let group = movable.filter { $0.rule.safety == safety }.sorted { $0.bytes > $1.bytes }
        guard !group.isEmpty else { continue }
        let total = group.reduce(0) { $0 + $1.bytes }
        let title = Style.safety(safety, Style.bold(Localization.uppercased(safety.title)))
            + "  " + Style.dim(safety.explanation)
        print()
        print(" " + title.padded(to: idWidth + nameWidth + 2) + Style.bold(Format.bytes(total)).leftPadded(to: sizeWidth))
        for finding in group {
            print(row(finding))
            if safety == .review || showAll { itemsOrHint(finding, limit: 3) }
        }
    }

    let others = report.findings.filter { !$0.locked && !$0.isCleanable }
    if !others.isEmpty {
        print()
        print(" " + Style.bold(L("CLEAN IT YOURSELF")) + "  " + Style.dim(L("the tool that owns it should do the deleting")))
        for finding in others {
            print(row(finding))
            switch finding.rule.cleanup {
            case .command(let command):
                print("     " + Style.dim(L("run:") + " ") + command)
            case .manual:
                print("     " + Style.dim(L("in:") + " ") + (finding.rule.cleanup.localizedSteps ?? ""))
            case .trash:
                break
            }
            if finding.targets.contains(where: { $0.command != nil }) || showAll { itemsOrHint(finding, limit: 5) }
        }
    }

    if !report.lockedFindings.isEmpty {
        print()
        print(" " + Style.bold(L("LOCKED")) + "  " + Style.dim(L("macOS hides these until your terminal has Full Disk Access")))
        print("   " + report.lockedFindings.map(\.rule.name).joined(separator: " · "))
        print("   " + Style.dim(L("System Settings › Privacy & Security › Full Disk Access › add your terminal app, then reopen it")))
    }

    let safe = report.cleanableBytes(.safe)
    let caution = report.cleanableBytes(.caution)
    let review = report.cleanableBytes(.review)
    let otherBytes = others.reduce(0) { $0 + $1.bytes }
    print()
    print(" " + L(
        "%@ of caches and build output comes back on its own (%@ safe · %@ caution).",
        Style.bold(Format.bytes(safe + caution)), Style.green(Format.bytes(safe)), Style.yellow(Format.bytes(caution))
    ))
    if review + otherBytes > 0 {
        print(" " + L("%@ more is yours to review, and %@ is best cleaned by its own tool.",
                      Style.magenta(Format.bytes(review)), Format.bytes(otherBytes)))
    }
    if let trash = report.trashBytes, trash > 0 {
        print(" " + L("The Trash already holds %@; empty it in Finder to get that space back.", Format.bytes(trash)))
    }
    let rootList = roots.map { Format.path($0) }.joined(separator: ", ")
    print(Style.dim(" " + L("Looked for build folders in %@. Scanned in %@ s.",
                            rootList.isEmpty ? L("no folders") : rootList, Format.decimal(report.duration))))
    print()
    var suggestions: [(String, String)] = []
    if safe > 0 {
        suggestions.append(("dustpan clean --safe", L("move the %@ marked SAFE to the Trash", Format.bytes(safe))))
    }
    let biggest = movable.filter { $0.rule.safety == .safe }.sorted { $0.bytes > $1.bytes }.prefix(2).map(\.rule.id)
    if !biggest.isEmpty {
        suggestions.append(("dustpan clean \(biggest.joined(separator: " "))", L("or pick by id")))
    }
    let width = (suggestions.map(\.0.count).max() ?? 0) + 3
    for (command, note) in suggestions {
        print(" " + command.padded(to: width) + Style.dim(note))
    }
    print(Style.dim(" " + L("Nothing is deleted: items go to the Trash, and you empty it when you're sure.")))
    print()
}

// MARK: clean

@MainActor func runClean() async {
    let dryRun = takeFlag("--dry-run", "-n")
    let assumeYes = takeFlag("--yes", "-y")
    let safeOnly = takeFlag("--safe")
    let olderThan = takeOption("--older-than").map { value -> Int in
        guard let days = Int(value.trimmingCharacters(in: CharacterSet(charactersIn: "d"))), days >= 0 else {
            printError(L("--older-than takes a number of days, e.g. --older-than 30"))
            exit(64)
        }
        return days
    }
    let rootsOption = takeOption("--roots")
    rejectLeftovers()

    var ids = arguments
    if safeOnly {
        ids += Catalog.rules.filter { $0.safety == .safe && $0.cleanup.isTrash }.map(\.id)
    }
    guard !ids.isEmpty else {
        printError(L("tell me what to clean: rule ids from dustpan scan, or --safe."))
        exit(64)
    }
    for id in ids where Catalog.rule(id: id) == nil {
        let guesses = Catalog.rules.map(\.id).filter { $0.contains(id) || id.contains($0) }
        let hint = guesses.isEmpty ? L("See dustpan rules.") : L("Did you mean %@?", guesses.joined(separator: ", "))
        printError(L("no rule called %@.", id) + " " + hint)
        exit(64)
    }

    let roots = rootsOption.map { $0.split(separator: ",").map { expandPath(String($0)) } }
    let options = ScanOptions(projectRoots: roots, ruleIDs: Set(ids))
    let line = ProgressLine()
    let report = await Scanner(options: options).scan { line.update($0) }
    line.clear()

    let cutoff = olderThan.map { Date().addingTimeInterval(-Double($0) * 86_400) }
    let interactive = isatty(STDIN_FILENO) == 1
    var chosen: [Target] = []
    var review: [(finding: Finding, targets: [Target])] = []
    var quit = Set<String>()
    print()
    for finding in report.findings {
        if finding.locked {
            print(" " + Style.dim(L("%@: locked, needs Full Disk Access.", finding.rule.name)))
            continue
        }
        guard finding.isCleanable else {
            switch finding.rule.cleanup {
            case .command(let command):
                print(" " + L("%@: Dustpan leaves this to its own tool. Run: %@", finding.rule.name, Style.bold(command)))
            case .manual:
                print(" " + L("%@: clean it in %@.", finding.rule.name, finding.rule.cleanup.localizedSteps ?? ""))
            case .trash:
                break
            }
            continue
        }
        let targets = finding.targets.filter { target in
            guard let cutoff else { return true }
            return (target.modified ?? .distantFuture) < cutoff
        }
        guard !targets.isEmpty else { continue }
        quit.formUnion(finding.rule.quitFirst)
        let size = Format.bytes(targets.reduce(0) { $0 + $1.bytes })
        print(" " + Style.safety(finding.rule.safety, "●") + " " + finding.rule.name.padded(to: 38) + Style.bold(size).leftPadded(to: 9)
            + Style.dim("  " + count(targets.count)))
        if finding.rule.safety == .review {
            // Apps, VMs, backups: never in bulk. Each one gets its own yes below.
            review.append((finding, targets))
            print(Style.dim("     " + L("%@ is marked Review, so each item needs its own yes.", finding.rule.name)))
            continue
        }
        chosen += targets
        for target in targets.prefix(dryRun ? .max : 4) {
            print(Style.dim("     " + Format.path(target.url)))
        }
        if !dryRun && targets.count > 4 { print(Style.dim("     " + L("… and %@ more", String(targets.count - 4)))) }
    }

    if !review.isEmpty {
        print()
        let items = review.flatMap { group in group.targets.map { (group.finding, $0) } }
        if dryRun {
            for (_, target) in items {
                print(Style.dim("     " + Format.path(target.url) + "  " + Format.bytes(target.bytes)))
            }
            chosen += items.map(\.1)
        } else if interactive {
            for (_, target) in items {
                let about = [Format.bytes(target.bytes), target.detail].compactMap { $0 }.joined(separator: " · ")
                print(" " + L("Move %@ (%@)? [y/N]", Style.bold(target.label), about) + " ", terminator: "")
                if isYes(readLine()) { chosen.append(target) }
            }
        } else {
            print(" " + Style.yellow(L(items.count,
                one: "Review items need you to confirm each one in a terminal, so %@ item was skipped.",
                other: "Review items need you to confirm each one in a terminal, so %@ items were skipped.")))
        }
    }

    let total = chosen.reduce(0) { $0 + $1.bytes }
    guard !chosen.isEmpty else {
        print(" " + L("Nothing to move.") + "\n")
        return
    }
    print()
    let running = runningApps()
    let owners = Set(chosen.compactMap { $0.owner(among: running)?.name })
    let quitList = quit.sorted().map { name in
        running.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } ? L("%@ (running)", name) : name
    } + owners.subtracting(quit).sorted().map { L("%@ (running)", $0) }
    if !quitList.isEmpty {
        print(" " + Style.yellow(L("Quit these first:")) + " " + quitList.joined(separator: ", "))
    }
    if dryRun {
        print(" " + L(chosen.count, one: "Dry run: %@ item, %@. Nothing was moved.",
                      other: "Dry run: %@ items, %@. Nothing was moved.", Format.bytes(total)) + "\n")
        return
    }
    if !assumeYes {
        guard interactive else {
            printError(L("not a terminal, so I can't ask. Pass --yes to confirm."))
            exit(1)
        }
        print(" " + L(chosen.count, one: "Move %@ item (%@) to the Trash? [y/N]",
                      other: "Move %@ items (%@) to the Trash? [y/N]", Style.bold(Format.bytes(total))) + " ", terminator: "")
        guard isYes(readLine()) else {
            print(" " + L("Nothing moved.") + "\n")
            return
        }
    }

    let result = Cleaner().clean(chosen)
    print()
    print(" " + Style.green(L(result.moved.count, one: "Moved %@ item (%@) to the Trash.",
                              other: "Moved %@ items (%@) to the Trash.", Format.bytes(result.movedBytes))))
    for failure in result.failures {
        print(" " + Style.red("✗ ") + Format.path(failure.target.url) + Style.dim(": " + failure.reason))
    }
    if result.movedBytes > 0 {
        print(" " + L("Empty the Trash when you're sure, and the space is yours again."))
    }
    print()
}

func isYes(_ answer: String?) -> Bool {
    let answer = (answer ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    return (["y", "yes"] + Localization.language.yesWords).contains(answer)
}

/// Apps with a Dock icon that are open right now.
func runningApps() -> [RunningApp] {
    NSWorkspace.shared.runningApplications.compactMap { app in
        guard app.activationPolicy == .regular, let name = app.localizedName else { return nil }
        return RunningApp(name: name, bundleID: app.bundleIdentifier)
    }
}

// MARK: rules

@MainActor func runRules() {
    let markdown = takeFlag("--markdown")
    rejectLeftovers()
    if markdown {
        print("| \(L("Rule")) | \(L("What it finds")) | \(L("Safety")) | \(L("Cleanup")) |")
        print("| --- | --- | --- | --- |")
        for category in Category.allCases {
            print("| **\(category.title)** | | | |")
            for rule in Catalog.rules where rule.category == category {
                let cleanup: String
                switch rule.cleanup {
                case .trash: cleanup = L("Trash")
                case .command(let command): cleanup = "`\(command.replacingOccurrences(of: "|", with: "\\|"))`"
                case .manual: cleanup = rule.cleanup.localizedSteps ?? ""
                }
                print("| `\(rule.id)` | \(rule.summary) | \(rule.safety.title) | \(cleanup) |")
            }
        }
        return
    }
    let badgeWidth = (Safety.allCases.map { Localization.uppercased($0.title).visibleWidth }.max() ?? 8) + 2
    for category in Category.allCases {
        print()
        print(" " + Style.bold(category.title))
        for rule in Catalog.rules where rule.category == category {
            let cleanup: String
            switch rule.cleanup {
            case .trash: cleanup = ""
            case .command(let command): cleanup = Style.dim("  " + L("run:") + " " + command)
            case .manual: cleanup = Style.dim("  " + L("in:") + " " + (rule.cleanup.localizedSteps ?? ""))
            }
            print("   " + Style.cyan(rule.id).padded(to: 26)
                + Style.safety(rule.safety, Localization.uppercased(rule.safety.title)).padded(to: badgeWidth) + rule.name + cleanup)
        }
    }
    print()
    print(Style.dim(" " + L(Catalog.rules.count, one: "%@ rule. Details for each: dustpan scan --all",
                            other: "%@ rules. Details for each: dustpan scan --all")))
    print()
}
