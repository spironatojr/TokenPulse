import Foundation
import TokenPulseCore

@main
struct TokenPulseCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "status"
        let force = args.contains("--force") || args.contains("-f")
        let limitsOnly = args.contains("--limits-only")
        let allowKeychain = args.contains("--keychain")

        let coordinator = UsageCoordinator()
        let settings = coordinator.stateStore.loadSettings()

        switch command {
        case "help", "-h", "--help":
            printHelp()

        case "version", "-v", "--version":
            print("Token Pulse v\(TokenPulseVersion.current) (build \(TokenPulseVersion.buildNumber))")

        case "themes":
            for t in PulseTheme.allThemes {
                let marker = (t.id == settings.themeId) ? "*" : " "
                print("\(marker) \(t.id.padding(toLength: 18, withPad: " ", startingAt: 0)) \(t.name) (\(t.isLight ? "light" : "dark"))  bg:\(t.backgroundHex) accent:\(t.accentHex)")
            }

        case "json":
            let records = await coordinator.refreshAll(force: force, limitsOnly: limitsOnly, order: settings.providerOrder, allowClaudeKeychain: allowKeychain || settings.useClaudeKeychain)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(records), let text = String(data: data, encoding: .utf8) {
                print(text)
            }

        case "usage-update", "update", "refresh":
            let records = await coordinator.refreshAll(force: force, limitsOnly: limitsOnly, order: settings.providerOrder, allowClaudeKeychain: allowKeychain || settings.useClaudeKeychain)
            for rec in records {
                let winSummary = rec.displayWindows().map { w in
                    "\(w.title)=\(Int(round(w.percent * 100)))%"
                }.joined(separator: " ")
                let status = winSummary.isEmpty ? (rec.usageStatusText.isEmpty ? "local-only" : rec.usageStatusText) : winSummary
                print("[\(rec.id)] \(rec.name)\(rec.tierLabel.isEmpty ? "" : " (\(rec.tierLabel))") · \(status) · 7d=\(PulseFormatting.formatTokenCount(rec.weekTotalTokens))")
            }

        case "status":
            let records = await coordinator.refreshAll(force: force, limitsOnly: limitsOnly, order: settings.providerOrder, allowClaudeKeychain: allowKeychain || settings.useClaudeKeychain)
            printStatusTable(records: records, l10n: L10n(preference: settings.language))

        default:
            fputs("Unknown command: \(command)\n\n", stderr)
            printHelp()
            exit(1)
        }
    }

    static func printStatusTable(records: [UsageRecord], l10n: L10n) {
        let now = Date()
        let weekTotal = records.reduce(0) { $0 + $1.weekTotalTokens }
        print("Token Pulse  ·  \(l10n.tokensThisWeek(PulseFormatting.formatTokenCount(weekTotal)))")
        print(String(repeating: "─", count: 56))
        for rec in records {
            let tier = rec.tierLabel.isEmpty ? "" : "  \(rec.tierLabel)"
            let email = rec.accountName.isEmpty ? "" : "  <\(rec.accountName)>"
            print("\(rec.name)\(tier)\(email)")
            let windows = rec.displayWindows(at: now)
            if rec.isSignedOut {
                let cmd = rec.providerID?.loginCommand ?? ""
                let hint = cmd.isEmpty ? "" : "  (\(cmd))"
                print("  \(l10n.signInRequired)\(hint)")
            } else if windows.isEmpty {
                let note = rec.usageStatusText.isEmpty ? (l10n.isPortuguese ? "Sem janelas de cota ativas" : "No active quota windows") : rec.usageStatusText
                print("  \(note)")
            } else {
                for w in windows {
                    let filled = Int(round(w.percent * 20))
                    let bar = String(repeating: "█", count: max(0, min(20, filled)))
                        + String(repeating: "░", count: max(0, 20 - min(20, filled)))
                    let pct = String(format: "%3d%%", Int(round(w.percent * 100)))
                    let reset = w.resetRemainingSeconds(at: now).map { PulseFormatting.formatDuration(seconds: $0, l10n: l10n) } ?? ""
                    let titlePad = l10n.windowTitle(w.title).padding(toLength: 10, withPad: " ", startingAt: 0)
                    print("  \(titlePad) [\(bar)] \(pct)  \(reset)")
                }
            }
            let todayWord = l10n.isPortuguese ? "Hoje" : "Today"
            let promptsWord = l10n.isPortuguese ? "Prompts hoje" : "Prompts today"
            print("  \(todayWord): \(PulseFormatting.formatTokenCount(rec.todayTotalTokens)) · 7d: \(PulseFormatting.formatTokenCount(rec.weekTotalTokens)) · \(promptsWord): \(rec.todayPrompts)")
            print(String(repeating: "─", count: 56))
        }
    }

    static func printHelp() {
        print("""
        tokenpulse-cli — Monitor Claude Code, Antigravity & Codex usage

        Usage:
          tokenpulse-cli status [--force]          Show formatted consumption & rate limits
          tokenpulse-cli usage-update [--force]    Refresh and write ~/.local/state/tokenpulse/usage/*.json
          tokenpulse-cli json [--force]            Output all provider UsageRecords as JSON
          tokenpulse-cli themes                    List all 11 official Themes
          tokenpulse-cli version                   Show Token Pulse SemVer version
        """)
    }
}
