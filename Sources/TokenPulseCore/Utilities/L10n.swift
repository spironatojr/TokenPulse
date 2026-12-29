import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case system = "system"
    case ptBR = "pt-BR"
    case en = "en"

    public var id: String { rawValue }
}

/// Complete localization catalog supporting automatic macOS system language detection
/// (`Locale.preferredLanguages`) plus manual override (Portuguese / English).
public struct L10n: Sendable {
    public let isPortuguese: Bool

    public init(preference: AppLanguage = .system, preferredLanguages: [String] = Locale.preferredLanguages) {
        switch preference {
        case .ptBR:
            self.isPortuguese = true
        case .en:
            self.isPortuguese = false
        case .system:
            let first = preferredLanguages.first?.lowercased() ?? "en"
            self.isPortuguese = first.hasPrefix("pt")
        }
    }

    public var locale: Locale {
        Locale(identifier: isPortuguese ? "pt_BR" : "en_US")
    }

    // MARK: - Hero Titles & Meta

    public var heroAgents: String { isPortuguese ? "Agentes" : "Agents" }
    public var heroBreakdown: String { isPortuguese ? "Detalhamento" : "Breakdown" }
    public var heroThemes: String { isPortuguese ? "Temas" : "Themes" }
    public var heroSettings: String { isPortuguese ? "Ajustes" : "Settings" }

    public var heroFallbackMeta: String { isPortuguese ? "VAMOS CRIAR ALGO LEGAL" : "LET'S MAKE SOMETHING COOL" }
    public var settingsMeta: String { "TOKEN PULSE · MACOS" }

    public func activeThemeMeta(_ name: String) -> String {
        isPortuguese ? "ATIVO: \(name.uppercased())" : "ACTIVE: \(name.uppercased())"
    }

    public func tokensThisWeek(_ formatted: String) -> String {
        isPortuguese ? "\(formatted) tokens esta semana" : "\(formatted) tokens this week"
    }

    public func tokensToday(_ formatted: String) -> String {
        isPortuguese ? "\(formatted) tokens hoje" : "\(formatted) tokens today"
    }

    public func mostlyModel(_ model: String) -> String {
        isPortuguese ? "Mais usado: \(model)" : "Mostly \(model)"
    }

    public func busiestDay(_ weekday: String) -> String {
        isPortuguese ? "Dia mais ativo: \(weekday)" : "Busiest day: \(weekday)"
    }

    public func promptsToday(_ count: Int) -> String {
        if isPortuguese {
            return "\(count) \(count == 1 ? "prompt" : "prompts") hoje"
        }
        return "\(count) \(count == 1 ? "prompt" : "prompts") today"
    }

    public func sessionsToday(_ count: Int) -> String {
        if isPortuguese {
            return "\(count) \(count == 1 ? "sessão" : "sessões") hoje"
        }
        return "\(count) \(count == 1 ? "session" : "sessions") today"
    }

    // MARK: - Window Titles & Durations

    public var durationNow: String { isPortuguese ? "agora" : "now" }

    public func windowTitle(_ canonical: String) -> String {
        guard isPortuguese else { return canonical }
        switch canonical {
        case "Session": return "Sessão"
        case "Weekly": return "Semanal"
        case "Monthly": return "Mensal"
        case "Spend limit": return "Limite"
        case "Limit": return "Limite"
        default:
            if let part = PulseFormatting.scopedPart(canonical) {
                return "\(part.model) \(windowTitle(part.window))"
            }
            return canonical
        }
    }

    public func windowUsed(title: String, percent: Int, resetsIn: String?) -> String {
        let displayTitle = windowTitle(title)
        if let resetsIn {
            return isPortuguese
                ? "\(displayTitle): \(percent)% usado · reseta em \(resetsIn)"
                : "\(displayTitle): \(percent)% used · resets in \(resetsIn)"
        }
        return isPortuguese
            ? "\(displayTitle): \(percent)% usado"
            : "\(displayTitle): \(percent)% used"
    }

    public func scopedUsed(model: String, percent: Int, windowCanonical: String) -> String {
        let win = windowTitle(windowCanonical).lowercased()
        return isPortuguese
            ? "\(model): \(percent)% da janela \(win)"
            : "\(model): \(percent)% of \(win)"
    }

    public func lastUpdatedAgo(_ duration: String) -> String {
        isPortuguese ? "Atualizado há \(duration)" : "Last updated \(duration) ago"
    }

    public var lastUpdatedJustNow: String { isPortuguese ? "Atualizado agora" : "Last updated just now" }
    public var cachedEstimate: String { isPortuguese ? "Estimativa em cache" : "Cached estimate" }

    // MARK: - Provider Sections & Actions

    public var last7Days: String { isPortuguese ? "Últimos 7 dias" : "Last 7 days" }
    public var signInRequired: String { isPortuguese ? "Login necessário" : "Sign-in required" }

    public func noUsageYet(command: String) -> String {
        isPortuguese ? "Sem uso registrado · execute \(command)" : "No usage recorded yet · run \(command)"
    }

    public func freeResets(count: Int, expiresIn: String?) -> String {
        if isPortuguese {
            let word = count == 1 ? "reset grátis" : "resets grátis"
            if let expiresIn { return "\(count) \(word) · expira em \(expiresIn)" }
            return "\(count) \(word) disponível"
        } else {
            let word = count == 1 ? "free reset" : "free resets"
            if let expiresIn { return "\(count) \(word) · expires in \(expiresIn)" }
            return "\(count) \(word) available"
        }
    }

    public func inlineFacts(todayTokens: String, prompts: Int, sessions: Int, activeDays: Int) -> String {
        if isPortuguese {
            return "\(todayTokens) hoje · \(prompts) prompts · \(sessions) sessões · \(activeDays)d ativos"
        }
        return "\(todayTokens) today · \(prompts) prompts · \(sessions) sessions · \(activeDays)d active"
    }

    public func tokenSplit(input: String, output: String, cache: String) -> String {
        if isPortuguese {
            return "ent \(input) · saí \(output) · cache \(cache)"
        }
        return "in \(input) · out \(output) · cache \(cache)"
    }

    public func sparklineDayTooltip(dayLabel: String, tokens: String) -> String {
        "\(dayLabel): \(tokens) tokens"
    }

    // Tooltips
    public var tipBreakdown: String { isPortuguese ? "Detalhamento de tokens por dia e modelo" : "Token breakdown by day & model" }
    public var tipRefresh: String { isPortuguese ? "Atualizar uso agora (R)" : "Refresh usage now (R)" }
    public var tipBack: String { isPortuguese ? "Voltar para Agentes (Esc)" : "Back to Agents (Esc)" }
    public var tipMoveUp: String { isPortuguese ? "Mover para cima (⌃↑)" : "Move up (⌃↑)" }
    public var tipMoveDown: String { isPortuguese ? "Mover para baixo (⌃↓)" : "Move down (⌃↓)" }
    public var tipHideBreakdown: String { isPortuguese ? "Ocultar detalhes de tokens" : "Hide token breakdown" }
    public var tipShowBreakdown: String { isPortuguese ? "Ver detalhes de tokens" : "Show token breakdown" }

    public func tipDefaultStar(isDefault: Bool, name: String, hotKey: String) -> String {
        if isDefault {
            if hotKey.isEmpty { return isPortuguese ? "Agente padrão" : "Default agent" }
            return isPortuguese
                ? "Agente padrão · Pressione \(hotKey) para abrir"
                : "Default agent · Press \(hotKey) to launch"
        }
        if hotKey.isEmpty {
            return isPortuguese ? "Definir \(name) como padrão" : "Make \(name) default"
        }
        return isPortuguese ? "Definir \(name) como padrão (\(hotKey))" : "Make \(name) default (\(hotKey))"
    }

    public func tipOpenTerminal(_ name: String) -> String {
        isPortuguese ? "Abrir \(name) no terminal" : "Open \(name) in terminal"
    }

    public func tipRunAuth(_ command: String) -> String {
        isPortuguese ? "Execute `\(command)` para autenticar" : "Run `\(command)` to authenticate"
    }

    // MARK: - Adding Agents

    public var heroAdd: String { isPortuguese ? "Adicionar agente" : "Add an agent" }
    public var heroSetUp: String { isPortuguese ? "Escolha um agente" : "Choose an agent" }
    public var addMeta: String { isPortuguese ? "CONECTE SUA CONTA" : "CONNECT YOUR ACCOUNT" }
    public var tipAdd: String { isPortuguese ? "Adicionar agente" : "Add an agent" }
    public var lookingForAccounts: String {
        isPortuguese ? "Procurando contas neste Mac…" : "Looking for accounts on this Mac…"
    }
    public var addHint: String {
        isPortuguese
            ? "Se você já entrou na conta, o agente aparece na hora. Se não, o Terminal abre para você entrar."
            : "If you are already signed in, the agent shows up right away. If not, Terminal opens so you can sign in."
    }
    public var alreadyListed: String { isPortuguese ? "Já está na lista" : "Already listed" }

    public func notInstalled(name: String, command: String) -> String {
        isPortuguese
            ? "O \(name) não foi encontrado neste Mac. O botão Instalar abre o Terminal com o comando oficial abaixo e, em seguida, `\(command)`."
            : "\(name) was not found on this Mac. Install opens Terminal with the official command below, then `\(command)`."
    }
    public var installInTerminal: String { isPortuguese ? "Instalar" : "Install" }
    public var copyCommand: String { isPortuguese ? "Copiar comando" : "Copy command" }
    public var commandCopied: String { isPortuguese ? "Copiado" : "Copied" }
    public var alreadyInstalled: String { isPortuguese ? "Já instalei, só entrar" : "Already installed, just sign in" }
    public var chooseAnother: String { isPortuguese ? "Escolher outro" : "Choose another" }

    public var removeFromList: String { isPortuguese ? "Remover da lista" : "Remove from list" }
    public var tipRemoveFromList: String {
        isPortuguese ? "Só tira do painel. Sua conta continua conectada na CLI." : "Only takes it off the panel. The CLI stays signed in."
    }

    /// Translates the notes the Grok and Kimi collectors write in English.
    public func providerNote(_ text: String) -> String {
        guard isPortuguese else { return text }
        if text == "Limits paused" { return "Limites pausados" }
        for name in [ProviderID.grok.displayName, ProviderID.kimi.displayName] {
            switch text {
            case "Open \(name) to update the limits. You don't need to sign in again.":
                return "Abra o \(name) para atualizar os limites. Não precisa entrar de novo."
            case "Couldn't reach \(name). Retrying shortly.":
                return "Sem resposta do \(name). Nova tentativa em instantes."
            case "\(name) limits unavailable":
                return "Limites do \(name) indisponíveis"
            case "\(name) usage service answered without limits.":
                return "O serviço do \(name) respondeu sem limites."
            default: continue
            }
        }
        return text
    }

    // MARK: - Bottom Quick Actions

    public var makeSomethingCool: String { isPortuguese ? "Faça algo legal" : "Make something cool" }
    public var tileTheme: String { isPortuguese ? "Tema" : "Theme" }
    public var tileBreakdown: String { isPortuguese ? "Detalhes" : "Breakdown" }
    public var tileRefresh: String { isPortuguese ? "Atualizar" : "Refresh" }
    public var tileSettings: String { isPortuguese ? "Ajustes" : "Settings" }

    // MARK: - Breakdown View

    public var filterAll: String { isPortuguese ? "Todos" : "All" }
    public var statToday: String { isPortuguese ? "HOJE" : "TODAY" }
    public var statPrompts: String { "PROMPTS" }
    public var statSessions: String { isPortuguese ? "SESSÕES" : "SESSIONS" }
    public var statAllTime: String { isPortuguese ? "TOTAL" : "ALL TIME" }
    public var tokensByDay: String { isPortuguese ? "Tokens por dia" : "Tokens by day" }
    public var tokensByModel: String { isPortuguese ? "Tokens por modelo" : "Tokens by model" }
    public var todayLabel: String { isPortuguese ? "Hoje" : "Today" }
    public var noModelLogsYet: String {
        isPortuguese ? "Nenhum log local de tokens encontrado ainda." : "No local model token logs found yet."
    }

    // MARK: - Themes View

    public var themesSectionHeader: String { isPortuguese ? "Temas" : "Themes" }

    // MARK: - Settings View

    public var globalShortcutsHeader: String { isPortuguese ? "Atalhos globais" : "Global shortcuts" }
    public var togglePanelTitle: String { isPortuguese ? "Abrir painel" : "Toggle panel" }
    public var togglePanelSubtitle: String {
        isPortuguese ? "Abre ou fecha o Token Pulse de qualquer tela" : "Open or close Token Pulse from anywhere"
    }
    public var launchDefaultTitle: String { isPortuguese ? "Abrir agente padrão ★" : "Launch default agent ★" }
    public func launchDefaultSubtitle(_ name: String) -> String {
        isPortuguese ? "Abre \(name) direto no terminal" : "Opens \(name) directly in terminal"
    }
    public var pressKeys: String { isPortuguese ? "Pressione teclas…" : "Press keys…" }
    public var tipRecordHotKey: String {
        isPortuguese ? "Clique para gravar um novo atalho global" : "Click to record a new global shortcut"
    }
    public var tipRecordingHotKey: String {
        isPortuguese ? "Pressione modificador + tecla (Esc cancela)" : "Press a modifier + key (Esc to cancel)"
    }
    public var resetShortcuts: String {
        isPortuguese ? "Restaurar padrões (⌃⌥X / ⌃⌥A)" : "Reset shortcuts to defaults (⌃⌥X / ⌃⌥A)"
    }

    public var displayAndPollingHeader: String { isPortuguese ? "Idioma e exibição" : "Language & display" }
    public var languageTitle: String { isPortuguese ? "Idioma" : "Language" }
    public var langSystem: String { isPortuguese ? "Sistema" : "System" }
    public var langPortuguese: String { "Português" }
    public var langEnglish: String { "English" }

    public var showMenuBarPctTitle: String { isPortuguese ? "Mostrar % na barra superior" : "Show % in menu bar" }
    public var showMenuBarPctSubtitle: String {
        isPortuguese ? "Exibe o percentual de cada agente ao lado do robô" : "Shows each agent's percentage beside the robot"
    }
    public var inlinePctTitle: String { isPortuguese ? "% ao lado da contagem" : "Inline % on meter rows" }
    public var inlinePctSubtitle: String {
        isPortuguese ? "Mostra o percentual junto ao tempo de reset" : "Shows percentage beside reset countdown"
    }
    public var refreshIntervalTitle: String { isPortuguese ? "Intervalo de atualização" : "Background refresh interval" }
    public var alarmThresholdTitle: String { isPortuguese ? "Limite de alerta na barra" : "Bar alarm threshold" }
    public var terminalLauncherTitle: String { isPortuguese ? "Terminal preferido" : "Terminal launcher" }
    public var checkUpdatesTitle: String { isPortuguese ? "Avisar sobre novas versões" : "Notify about new versions" }
    public var checkUpdatesSubtitle: String {
        isPortuguese ? "Consulta o GitHub uma vez por dia" : "Checks GitHub once a day"
    }
    public func updateAvailable(_ version: String) -> String {
        isPortuguese ? "Nova versão: \(version)" : "New version: \(version)"
    }
    public var updateDownload: String { isPortuguese ? "Baixar" : "Download" }
    public var stateDirButton: String { isPortuguese ? "Pasta Dados" : "State Dir" }
    public var quitAppButton: String { isPortuguese ? "Sair" : "Quit App" }

    public func settingsFooter(version: String, toggleHint: String, launchHint: String) -> String {
        if isPortuguese {
            return "v\(version) · \(toggleHint) painel · \(launchHint) ★ · R atualiza · Esc fecha"
        }
        return "v\(version) · \(toggleHint) panel · \(launchHint) ★ · R refresh · Esc close"
    }

    // MARK: - Menu Bar Context Menu

    public func menuOpenPanel(_ hint: String) -> String {
        isPortuguese ? "Abrir Token Pulse\(hint)" : "Open Token Pulse\(hint)"
    }
    public func menuLaunchDefault(_ name: String, hint: String) -> String {
        isPortuguese ? "Abrir \(name) ★\(hint)" : "Launch \(name) ★\(hint)"
    }
    public var menuRefreshNow: String { isPortuguese ? "Atualizar agora" : "Refresh Usage Now" }
    public var menuBreakdown: String { isPortuguese ? "Detalhamento de Tokens" : "Token Breakdown" }
    public var menuSwitchTheme: String { isPortuguese ? "Trocar Tema…" : "Switch Theme…" }
    public var menuQuit: String { isPortuguese ? "Sair do Token Pulse" : "Quit Token Pulse" }
}
