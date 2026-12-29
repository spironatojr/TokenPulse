import SwiftUI
import AppKit
import TokenPulseCore

/// Picks an agent to put on the panel. An agent whose CLI is missing first shows its install command.
struct AddProviderView: View {
    @ObservedObject var viewModel: AgentsViewModel
    let style: PulseStyle
    let onClose: () -> Void

    @State private var isCopied = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        let l10n = viewModel.l10n
        if let provider = viewModel.installing {
            installStep(provider, l10n: l10n)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                PanelSeparator(style: style)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ProviderID.allCases) { provider in
                        ProviderTile(
                            provider: provider,
                            isListed: viewModel.isListed(provider),
                            style: style,
                            tooltip: viewModel.isListed(provider) ? l10n.alreadyListed : provider.displayName
                        ) {
                            if viewModel.add(provider) { onClose() }
                        }
                    }
                }
                Text(l10n.addHint)
                    .font(PulseStyle.fontCaption)
                    .foregroundColor(style.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func installStep(_ provider: ProviderID, l10n: L10n) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelSeparator(style: style)
            HStack(alignment: .top, spacing: 12) {
                ProviderMarkView(providerId: provider.rawValue, theme: style.theme, size: 22)
                Text(l10n.notInstalled(name: provider.displayName, command: provider.loginCommand))
                    .font(PulseStyle.fontBodySmall)
                    .foregroundColor(style.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(provider.installCommand)
                .font(PulseStyle.fontCaption)
                .foregroundColor(style.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(style.tileFill)

            HStack(spacing: 10) {
                QuickActionTile(systemName: "terminal", title: l10n.installInTerminal, style: style) {
                    viewModel.signIn(provider, command: provider.installAndLoginCommand)
                    onClose()
                }
                QuickActionTile(
                    systemName: isCopied ? "checkmark" : "doc.on.doc",
                    title: isCopied ? l10n.commandCopied : l10n.copyCommand,
                    style: style
                ) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(provider.installCommand, forType: .string)
                    isCopied = true
                }
            }

            HStack {
                PanelTextLink(text: l10n.chooseAnother, style: style) {
                    isCopied = false
                    viewModel.installing = nil
                }
                Spacer()
                PanelTextLink(text: l10n.alreadyInstalled, style: style) {
                    viewModel.signIn(provider, command: provider.loginCommand)
                    onClose()
                }
            }
        }
    }
}

private struct ProviderTile: View {
    let provider: ProviderID
    let isListed: Bool
    let style: PulseStyle
    let tooltip: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let hot = isHovered && !isListed
        Button(action: action) {
            VStack(spacing: 8) {
                ProviderMarkView(providerId: provider.rawValue, theme: style.theme, size: 22)
                Text(provider.displayName)
                    .font(PulseStyle.fontCaptionBold)
                    .foregroundColor(hot ? style.accent : style.foreground)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .opacity(isListed ? 0.5 : 1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(hot ? style.tileHoverFill : style.tileFill)
            .overlay(alignment: .topTrailing) {
                if isListed {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(style.accent)
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isListed)
        .onHover { isHovered = $0 }
        .help(tooltip)
    }
}

private struct PanelTextLink: View {
    let text: String
    let style: PulseStyle
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(PulseStyle.fontCaption)
                .underline(isHovered)
                .foregroundColor(isHovered ? style.accent : style.dim)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
