import SwiftUI
import TokenPulseCore

/// Main TokenPulse floating panel view.
struct AgentsPanelView: View {
    @ObservedObject var viewModel: AgentsViewModel
    let onClose: () -> Void
    let onQuit: () -> Void

    private let starterColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        let style = viewModel.style
        let needsScroll = (viewModel.activePage != .index && viewModel.activePage != .add)
        // Four or more agents can be taller than the panel's limit; only then does the list scroll.
        let mayOverflow = !needsScroll && viewModel.records.count > 3

        Group {
            if mayOverflow {
                ViewThatFits(in: .vertical) {
                    panelBody(style: style)
                    ScrollView(.vertical, showsIndicators: false) {
                        panelBody(style: style)
                    }
                }
            } else if needsScroll {
                ScrollView(.vertical, showsIndicators: false) {
                    panelBody(style: style)
                }
                .frame(maxHeight: 680)
            } else {
                panelBody(style: style)
            }
        }
        .frame(width: PulseStyle.panelWidth)
        .fixedSize(horizontal: true, vertical: !needsScroll && !mayOverflow)
        .background(style.background)
        .overlay(
            Rectangle()
                .strokeBorder(style.accent, lineWidth: PulseStyle.borderWidth)
        )
        .preferredColorScheme(viewModel.theme.isLight ? .light : .dark)
    }

    @ViewBuilder
    func panelBody(style: PulseStyle) -> some View {
        let alarmThreshold = Double(viewModel.settings.alarmThresholdPercent) / 100.0
        let l10n = viewModel.l10n

        VStack(alignment: .leading, spacing: PulseStyle.panelGap) {
                // ---------- Hero: Robot · Agents / Rotating Summary · Action Buttons ----------
                HStack(alignment: .center, spacing: 0) {
                    AgentRobotView(color: style.foreground, size: 26)
                        .frame(width: 28, height: 28, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.heroTitle)
                            .font(PulseStyle.fontTitleBold)
                            .foregroundColor(style.foreground)
                            .lineLimit(1)

                        Text(viewModel.heroMeta)
                            .font(PulseStyle.fontCaptionBold)
                            .tracking(1.2)
                            .foregroundColor(style.heroDim)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .opacity(viewModel.activePage == .index ? viewModel.metaOpacity : 1.0)
                    }
                    .padding(.leading, 14)

                    Spacer(minLength: 10)

                    HStack(spacing: 6) {
                        if viewModel.activePage == .index {
                            if viewModel.isBlankSlate {
                                PanelHeroButton(
                                    systemName: "slider.horizontal.3",
                                    tooltip: l10n.tileSettings,
                                    style: style
                                ) {
                                    viewModel.activePage = .settings
                                }
                            } else {
                                PanelHeroButton(
                                    systemName: "plus",
                                    tooltip: l10n.tipAdd,
                                    style: style
                                ) {
                                    viewModel.activePage = .add
                                }

                                PanelHeroButton(
                                    systemName: "doc.text",
                                    tooltip: l10n.tipBreakdown,
                                    style: style,
                                    isActive: false
                                ) {
                                    viewModel.openBreakdown(for: nil)
                                }
                            }

                            PanelHeroButton(
                                systemName: "arrow.clockwise",
                                tooltip: l10n.tipRefresh,
                                style: style,
                                isSpinning: viewModel.isRefreshing
                            ) {
                                viewModel.refreshNow()
                            }
                        } else {
                            PanelHeroButton(
                                systemName: "xmark",
                                tooltip: l10n.tipBack,
                                style: style
                            ) {
                                viewModel.activePage = .index
                            }
                        }
                    }
                }

                // ---------- Active Page Content ----------
                switch viewModel.activePage {
                case .add:
                    AddProviderView(viewModel: viewModel, style: style, onClose: onClose)

                case .index where viewModel.isBlankSlate:
                    if viewModel.hasLoaded {
                        AddProviderView(viewModel: viewModel, style: style, onClose: onClose)
                    } else {
                        Text(l10n.lookingForAccounts)
                            .font(PulseStyle.fontBodySmall)
                            .foregroundColor(style.dim)
                    }

                case .index:
                    VStack(alignment: .leading, spacing: PulseStyle.panelGap) {
                        if let version = viewModel.availableUpdate {
                            UpdateBanner(
                                text: l10n.updateAvailable(version),
                                actionTitle: l10n.updateDownload,
                                style: style
                            ) {
                                viewModel.openDownloadPage()
                                onClose()
                            }
                        }

                        ForEach(Array(viewModel.records.enumerated()), id: \.element.id) { idx, record in
                            ProviderSectionView(
                                record: record,
                                index: idx,
                                totalCount: viewModel.records.count,
                                isDefault: viewModel.defaultProviderId == record.id,
                                launchHotKeyLabel: viewModel.settings.launchDefaultAgentHotKey.enabled ? viewModel.settings.launchDefaultAgentHotKey.displayString : "",
                                isExpanded: viewModel.expandedProviderId == record.id,
                                isHighlighted: viewModel.highlightedIndex == idx,
                                showInlinePercent: viewModel.settings.showInlinePercentages,
                                alarmThreshold: alarmThreshold,
                                now: viewModel.now,
                                style: style,
                                l10n: l10n,
                                onMakeDefault: { viewModel.setDefaultProvider(record.id) },
                                onLaunchCLI: {
                                    viewModel.launchProviderTerminal(record)
                                    onClose()
                                },
                                onSignIn: {
                                    if let provider = record.providerID, viewModel.add(provider) { onClose() }
                                },
                                onEnableKeychain: {
                                    viewModel.activePage = .settings
                                },
                                onRemove: { viewModel.remove(record.id) },
                                onToggleExpand: { viewModel.toggleExpanded(record.id) },
                                onMoveUp: { viewModel.moveProvider(id: record.id, delta: -1) },
                                onMoveDown: { viewModel.moveProvider(id: record.id, delta: 1) }
                            )
                        }

                        // ---------- Bottom Grid Section (exact match to ai-agents-panel.webp) ----------
                        PanelSeparator(style: style)

                        VStack(alignment: .leading, spacing: 12) {
                            PanelSectionHeader(text: l10n.makeSomethingCool, style: style)

                            LazyVGrid(columns: starterColumns, spacing: 10) {
                                QuickActionTile(
                                    systemName: "paintpalette.fill",
                                    title: l10n.tileTheme,
                                    style: style
                                ) {
                                    viewModel.activePage = .themes
                                }

                                QuickActionTile(
                                    systemName: "chart.bar.xaxis",
                                    title: l10n.tileBreakdown,
                                    style: style
                                ) {
                                    viewModel.openBreakdown(for: nil)
                                }

                                QuickActionTile(
                                    systemName: "arrow.triangle.2.circlepath",
                                    title: l10n.tileRefresh,
                                    style: style
                                ) {
                                    viewModel.refreshNow()
                                }

                                QuickActionTile(
                                    systemName: "slider.horizontal.3",
                                    title: l10n.tileSettings,
                                    style: style
                                ) {
                                    viewModel.activePage = .settings
                                }
                            }
                        }
                    }

                case .breakdown:
                    TokenBreakdownView(viewModel: viewModel, style: style)

                case .themes:
                    ThemePickerView(viewModel: viewModel, style: style)

                case .settings:
                    SettingsView(viewModel: viewModel, style: style, onQuit: onQuit)
                }
            }
            .padding(PulseStyle.panelPadding)
    }
}
