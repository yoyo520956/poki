import SwiftUI

/// The Poki Loopback Shortcut where the loopback is set up in Settings and in Screen History's settings:
/// the way to the step by step page, Run, and when it last ran.
struct CellularShortcutSection: View {
    @ObservedObject private var reconnect = LoopbackShortcut.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            NavigationLink {
                LoopbackShortcutPage().settingsPage()
            } label: {
                SettingsRow(title: reconnect.isSetUp ? "它是怎么装上的" : "一步一步装上它", symbol: "list.number",
                            accessory: reconnect.isSetUp ? .done : nil)
            }
            .accessibilityIdentifier("cellularShortcut.guide")
            if reconnect.canRun {
                // It asks Poki first and changes nothing while the connection is fine, so it can
                // be run whenever the loopback is off (the owner, 2026-11-20).
                Button {
                    openURL(LoopbackShortcut.run)
                } label: {
                    SettingsRow(title: "运行快捷指令", symbol: "play", accessory: .leaves)
                }
                .accessibilityIdentifier("cellularShortcut.run")
            }
            LoopbackShortcutLastRun()
        } header: {
            Group {
                SettingsHeader("Poki Loopback 快捷指令")
            }
            .settingsHeader()
        } footer: {
            Group {
                Text("断开了它自己把 loopback 接回来，Wi-Fi 和流量下都管用。装一次就够。")
            }
            .settingsFooter()
        }
    }
}

/// When the shortcut last asked Poki, one row.
struct LoopbackShortcutLastRun: View {
    @ObservedObject private var reconnect = LoopbackShortcut.shared

    private var lastRun: String {
        guard let at = reconnect.lastAt else { return AppLocalization.text(LocalizedStringResource("还没装")) }
        if !reconnect.lastWorked { return AppLocalization.text(LocalizedStringResource("没连上")) }
        return at.formatted(.relative(presentation: .named))
    }

    var body: some View {
        SettingsRow(title: "上次运行", symbol: "clock", value: lastRun, warns: reconnect.lastAt != nil && !reconnect.lastWorked)
            .accessibilityIdentifier("cellularShortcut.lastRun")
    }
}

/// Setting up the Poki Loopback Shortcut, one small step at a time with the button for it right there
/// (the owner, Nov 21 2026: "一步一步，简单省事"). Sections of a Form: the start flow's page
/// puts its hero on top, Settings' page its title.
struct LoopbackShortcutSteps: View {
    @Environment(AppModel.self) private var model
    @ObservedObject private var reconnect = LoopbackShortcut.shared
    @Environment(\.openURL) private var openURL

    /// The app picked on the loopback page, which the shortcut has to turn on.
    private var appName: String? { LoopbackChoice.chosen(model.setup.proxyApp)?.name }

    var body: some View {
        Section {
            GuideLine(number: 1, text: "点下面的「获取快捷指令」。")
            GuideLine(number: 2, text: "点「添加快捷指令」。")
            if let appName {
                GuideLine(number: 3, text: "问 VPN 的时候选 \(appName)。")
            } else {
                GuideLine(number: 3, text: "问 VPN 的时候，选 loopback 那一步用的 App。")
            }
            GuideLine(number: 4, text: "问自动化的时候打开它，「运行前询问」保持关着。")
            Button("获取快捷指令", systemImage: "square.2.layers.3d") { openURL(reconnect.take(model: model)) }
                .accessibilityIdentifier("cellularShortcut.get")
        } header: {
            Group {
                Text("1. 添加快捷指令")
            }
            .settingsHeader()
        }

        Section {
            if reconnect.canRun {
                Button("运行快捷指令", systemImage: "play") { openURL(LoopbackShortcut.run) }
                    .accessibilityIdentifier("cellularShortcut.runOnce")
            }
            LoopbackShortcutLastRun()
        } header: {
            Group {
                Text("2. 试一次")
            }
            .settingsHeader()
        } footer: {
            Group {
                if reconnect.isSetUp && reconnect.lastWorked {
                    Text("成了。以后 loopback 它自己修。")
                } else if reconnect.isSetUp {
                    Text("跑了，但 loopback 没起来。检查 loopback 第 2 步，再跑一次。")
                } else {
                    Text("运行一次后，查看“上次运行”状态。")
                }
            }
            .settingsFooter()
        }

        Section {
            NavigationLink {
                HistoryShortcutGuide().settingsPage().outsideStartFlow().onAppear { reconnect.asked = true }
            } label: {
                Text("没有自动化？手动添加")
            }
            .accessibilityIdentifier("cellularShortcut.byHand")
        } footer: {
            Group {
                Text("只在快捷指令没问自动化的时候用。")
            }
            .settingsFooter()
        }
    }
}

/// Settings' page for the shortcut: the same steps as the start flow.
struct LoopbackShortcutPage: View {
    var body: some View {
        Form { LoopbackShortcutSteps() }
            .navigationTitle(AppLocalization.text("Poki Loopback 快捷指令"))
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// A numbered line of a walk-through: the number in a circle, then one short thing to do.
struct GuideLine: View {
    var number: Int
    var text: LocalizedStringKey
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "\(number).circle") }
            .font(.allo(.subheadline))
    }
}

/// The Wi-Fi automation added by hand, for an iPhone where the shared shortcut arrives without it.
/// The shortcut itself comes from the link, so the automation only has to run it.
struct HistoryShortcutGuide: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                GuideLine(number: 1, text: "打开快捷指令，点自动化。")
                GuideLine(number: 2, text: "点加号，再点 Wi-Fi。")
                GuideLine(number: 3, text: "选「任何网络」，再选「离开 Wi-Fi 时」的选项。")
                GuideLine(number: 4, text: "选「立即运行」，然后点下一步。")
                GuideLine(number: 5, text: "选 Poki Loopback，然后点完成。")
                Button("打开快捷指令", systemImage: "arrow.up.forward.app") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
                .accessibilityIdentifier("cellularShortcut.openShortcuts")
            } footer: {
                Group {
                    Text("老版本 iOS 上，自动化是快捷指令底部的标签页。")
                }
                .settingsFooter()
            }
        }
        .navigationTitle(AppLocalization.text("手动添加"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
