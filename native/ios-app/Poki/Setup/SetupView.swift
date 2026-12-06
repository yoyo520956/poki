import SwiftUI
import UniformTypeIdentifiers

/// Setup, one step per page (ESP-139 board 03). Steps the phone can check by itself (the loopback,
/// pairing, location and Live Activities) move on when they pass; steps it can't (Poki Runner,
/// Developer Mode, UI Automation) keep a switch the person turns on, and Continue lights up after it.
/// Steps that send the person to Settings put the step and what to tap in the Live Activity.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var index: Int
    private let steps = SetupStep.shown

    init(start: Int) { _index = State(initialValue: start) }

    /// The first step not done, where setup opens.
    @MainActor static func firstOpen(_ model: AppModel) -> Int {
        SetupStep.shown.firstIndex { !model.isDone($0) } ?? 0
    }

    private var step: SetupStep { steps[index] }

    var body: some View {
        SitePage {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(step.pageTitle).site(30, .heavy, line: 36, tracking: -0.02).fixedSize(horizontal: false, vertical: true)
                            Text(step.pageSummary).site(15, line: 21).foregroundStyle(Site.c3).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 24).padding(.top, 28)
                        VStack(alignment: .leading, spacing: 0) { content }.padding(.bottom, 24)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(step)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        // The button sits in its own bar in the page colour, so a long page (an open proxy app at a
        // larger text size) scrolls up out from under it instead of showing through around it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            mainButton.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                .background(Site.page(scheme).ignoresSafeArea(edges: .bottom))
        }
        .onChange(of: checkedByPhone) { was, now in
            if !was, now, step != .loopback { advanceSoon() }
        }
        // The loopback moves on when it comes on while this page is open, when the first check after
        // opening finds it already on (a proxy app set up before Poki: the page opened on `checking`),
        // and when Poki's own session opens without it (ESP-448).
        .onChange(of: model.isDone(.loopback)) { was, now in
            // Not past the cellular shortcut the first time: it is asked for on this page (the
            // owner, 2026-11-19), and the button below still goes on.
            if step == .loopback, !was, now, HistoryReconnect.shared.asked { advanceSoon() }
        }
        .onAppear { model.loopback.resume(); reconnectBuiltIn() }
        .onChange(of: step) { _, now in if now == .loopback { reconnectBuiltIn() } }
        // Leaving the pairing step in Poki (another step, or closing setup) stops the pairing and its
        // background keep-alive. Going to Settings is not leaving.
        .onChange(of: index) { old, _ in if steps[old] == .pairing { model.leftPairing() } }
        .onDisappear { model.leftPairing() }
    }

    /// The current step's own check passed: the pairing took, location and Live Activities are on.
    private var checkedByPhone: Bool { step == .pairing || step == .background ? model.isDone(step) : false }

    private var header: some View {
        HStack(spacing: 12) {
            Button { index == 0 ? dismiss() : withAnimation(.snappy) { index -= 1 } } label: {
                Text(verbatim: "‹").site(17, line: 22).frame(minWidth: 20, minHeight: 32, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(index == 0 ? Text("关闭") : Text("返回"))
            HStack(spacing: 4) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule().fill(i <= index ? Color.white : Color.white.opacity(0.28)).frame(height: 4)
                }
            }
            .accessibilityHidden(true)
            Text("第 \(index + 1) 步，共 \(steps.count) 步").site(13, line: 16).foregroundStyle(Site.c4).monospacedDigit()
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .runner:
            InstructionsCard(lines: [
                "用安装 Poki 的同一套工具和 Apple ID 安装 **Poki Runner**（poki-runner-unsigned.ipa）.",
                "打开「设置 › 通用 › VPN 与设备管理」，点你的 Apple ID，再点「信任」。",
                "别自己去开 Poki Runner。需要这部 iPhone 时，Poki 会启动它。",
            ])
            SetupFootnote(text: "免费 Apple ID 下，自签名应用 7 天过期、同时最多 3 个；Poki 和 Poki Runner 占 2 个。用免费 Apple ID 签名时，安装 external-connection 包，并用 LocalDevVPN 或兼容的 VPN。")
            ConfirmCard(step: .runner, title: "Poki Runner 已装好并信任", isOn: binding(\.runnerInstalled))
        case .developerMode:
            InstructionsCard(lines: [
                SetupStep.inProcess ? "打开「设置 › 隐私与安全性 › 开发者模式」。" : "打开「设置 › 隐私与安全性 › 开发者模式」。Poki Runner 装好后它才出现。",
                "打开开发者模式，然后点「重启」。",
                "重启后解锁这部 iPhone，点「打开」。",
            ])
            ConfirmCard(step: .developerMode, title: "开发者模式已打开", isOn: binding(\.developerMode))
        case .loopback: LoopbackPage()
        case .pairing: PairingPage()
        case .automation:
            InstructionsCard(lines: [
                "打开「设置 › 开发者」。 开发者模式打开后它才出现。",
                "打开「启用 UI 自动化」。",
            ])
            ConfirmCard(step: .automation, title: "UI 自动化已打开", isOn: binding(\.uiAutomation))
        case .background: BackgroundPage()
        }
    }

    private func binding(_ key: WritableKeyPath<SetupState, Bool>) -> Binding<Bool> {
        Binding(get: { model.setup[keyPath: key] }, set: { model.setup[keyPath: key] = $0 })
    }

    @ViewBuilder private var mainButton: some View {
        if step == .pairing, let action = PairingPage.mainAction(model) {
            CapsuleButton(title: action.title, height: 54) { action.run(model) }
        } else if index == steps.count - 1 {
            CapsuleButton(title: "已完成", height: 54) { dismiss() }
        } else {
            CapsuleButton(title: "继续", height: 54, enabled: model.isDone(step)) { advance() }
        }
    }

    /// The built-in connection was chosen and set up before, but it goes down whenever Poki is off, so
    /// the step opened on "还没开" with nothing to tap in view: it is dialled again here, and the
    /// check that follows moves the page on.
    private func reconnectBuiltIn() {
        reconnectBuiltInIfNeeded(model, for: step)
    }

    private func advanceSoon() {
        let from = index
        Task { try? await Task.sleep(for: .milliseconds(600)); if index == from { advance() } }
    }

    private func advance() {
        guard index < steps.count - 1 else { return }
        withAnimation(.snappy) { index += 1 }
    }
}

extension SetupStep {
    /// The page's title (board 03: title case).
    var pageTitle: String {
        switch self {
        case .runner: AppLocalization.text("安装 Poki Runner")
        case .developerMode: AppLocalization.text("打开开发者模式")
        case .loopback: AppLocalization.text("打开本地连接")
        case .pairing: AppLocalization.text("配对这部 iPhone")
        case .automation: AppLocalization.text("允许 UI 自动化")
        case .background: AppLocalization.text("让 Poki 保持运行")
        }
    }

    var pageSummary: LocalizedStringKey {
        switch self {
        case .runner: "替 agent 点按打字的帮手 App。Poki 启动它，你不用去开。"
        case .developerMode: SetupStep.inProcess ? "让 Poki 用上这部 iPhone 的开发者服务。" : "让这部 iPhone 能跑 Poki Runner。"
        case .loopback: "Poki 需要一个帮手 App 才能用这部 iPhone。选一个，按步骤做，看它变绿。"
        case .pairing: "给 Poki 一把属于这部 iPhone 的钥匙。钥匙只存在本机。"
        case .automation: SetupStep.inProcess ? "让 Poki 控制其他 App。" : "让 Poki Runner 控制其他 App。"
        case .background: "让 Poki 在后台一直跑。"
        }
    }
}

/// Opens Settings with the step in the Live Activity.
@MainActor func openSettings(_ model: AppModel, for step: SetupStep?) {
    if let step, step != .pairing { model.guide(step) }
    if let url = settingsURL(for: step) { UIApplication.shared.open(url) }
}

/// Reconnects Poki's built-in tunnel when opening the loopback setup step, unless an external
/// loopback is already working or the tunnel is already up, busy, or locked by a session.
@MainActor private func reconnectBuiltInIfNeeded(_ model: AppModel, for step: SetupStep) {
    guard step == .loopback, model.setup.loopback == .builtIn, model.tunnel.available,
          !model.loopback.isWorking, !model.tunnel.connected, !model.tunnel.busy, !model.connectionInUse else { return }
    Task { try? await model.tunnel.connect(); model.loopback.check() }
}

func settingsURL(for step: SetupStep?) -> URL? {
    // 系统配置步骤打开设置首页；后台权限等步骤仍打开 Poki 的 App 权限页。
    switch step {
    case .runner?, .developerMode?, .pairing?, .automation?:
        return URL(string: "App-prefs:")
    default:
        return URL(string: UIApplication.openSettingsURLString)
    }
}

private struct InstructionsCard: View {
    var lines: [String]
    var body: some View {
        NumberedLines(lines: lines).padding(16).glassCard()
            .padding(.horizontal, 20).padding(.top, 24)
    }
}

private struct SetupFootnote: View {
    var text: LocalizedStringKey
    var body: some View {
        Text(text).site(13, line: 18).foregroundStyle(Site.c4).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 36).padding(.top, 10)
    }
}

/// 打开设置 and the switch for a step the phone can't check.
private struct ConfirmCard: View {
    @Environment(AppModel.self) private var model
    var step: SetupStep
    var title: LocalizedStringKey
    @Binding var isOn: Bool
    var body: some View {
        VStack(spacing: 0) {
            OpenSettingsRow(step: step)
            Toggle(isOn: $isOn) { Text(title).site(17, line: 22).frame(maxWidth: .infinity, alignment: .leading) }
                .toggleStyle(SiteToggleStyle())
                .padding(.vertical, 10).padding(.horizontal, 16)
        }
        .glassCard()
        .padding(.horizontal, 20).padding(.top, 20)
    }
}

private struct OpenSettingsRow: View {
    @Environment(AppModel.self) private var model
    var step: SetupStep
    var divider = true
    var body: some View {
        Button { openSettings(model, for: step) } label: {
            HStack(spacing: 10) {
                Image(systemName: "gear").font(.system(size: 17, weight: .bold)).frame(width: 18)
                Text("打开“设置”").site(17, line: 22).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 13).padding(.horizontal, 16).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { if divider { Site.edge.frame(height: 1) } }
    }
}

/// A row of plain text actions inside a glass card: "导入配对文件 ›", "取消配对".
private struct GlassActionRow: View {
    var title: LocalizedStringKey
    var color: Color = Site.text
    var chevron = false
    var divider = true
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).site(17, line: 22).foregroundStyle(color)
                Spacer()
                if chevron { Text(verbatim: "›").site(17, line: 22).foregroundStyle(Site.c4) }
            }
            .padding(.vertical, 13).padding(.horizontal, 16).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { if divider { Site.edge.frame(height: 1) } }
    }
}

private struct SectionCaption: View {
    var text: LocalizedStringKey
    var body: some View {
        Text(text).site(13, line: 16).foregroundStyle(Site.c4)
            .padding(.leading, 36).padding(.trailing, 20).padding(.top, 24).padding(.bottom, 8)
    }
}

/// An icon and a sentence on the blue: a problem, a state.
private struct NoteLine: View {
    var symbol: String
    var color: Color = Site.text
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(color)
            Text(text).site(15, line: 20).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: 3, loopback

/// The loopback in three parts a child can follow (the owner, Nov 21 2026: "pick just ONE proxy app and
/// follow its guidance"): pick one app, do what it says, see it turn green. Installed apps come first;
/// LocalDevVPN is the free one for people with none. The chosen app's steps and its button sit right
/// under the list, so nobody opens two apps' pages and mixes them up. Sections of the step's Form.
private struct LoopbackPage: View {
    @Environment(AppModel.self) private var model
    /// In the start flow the Poki Loopback Shortcut has a page of its own after this one.
    var hero = false
    @State private var showsAll = false
    @State private var copied = false

    var body: some View {
        let monitor = model.loopback
        let localTrouble = monitor.isWorking ? nil : model.localSessionTrouble
        let localReady = !monitor.isWorking && localTrouble == nil
            && (model.hasOpenInProcessSession || model.runner.code == "local_ddi" || model.mountedImageStandsIn)
        let chosen = LoopbackChoice.chosen(model.setup.proxyApp)

        Section {
            ForEach(listed(chosen: chosen)) { choice in
                Button { pick(choice) } label: { choiceRow(choice, chosen: chosen?.id == choice.id) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("loopback.pick.\(choice.id)")
            }
            if !showsAll && LoopbackChoice.all.count > listed(chosen: chosen).count {
                Button("显示所有 App") { withAnimation { showsAll = true } }
                    .accessibilityIdentifier("loopback.showAll")
            }
        } header: {
            Group {
                Text("1. 选一个 App")
            }
            .settingsHeader()
        } footer: {
            Group {
                Text("只选一个。这些 App 里有用着的就选它；还没有？选 LocalDevVPN，免费。")
            }
            .settingsFooter()
        }
        .disabled(externalLocked)

        if let chosen {
            Section {
                ForEach(Array(chosen.steps.enumerated()), id: \.offset) { i, line in
                    Label { Text(LocalizedStringKey(line)) } icon: { Image(systemName: "\(i + 1).circle") }
                        .font(.allo(.subheadline))
                }
                actions(chosen)
            } header: {
                Group {
                    Text("2. 照它说的做")
                }
                .settingsHeader()
            } footer: {
                Group {
                    if !chosen.documented {
                        Text("别人说这个在 \(chosen.name) 里能用，第 3 步会告诉你灵不灵。")
                    } else if !chosen.minimumVersion.isEmpty {
                        Text("\(chosen.name) \(chosen.minimumVersion) 或更高版本。")
                    }
                }
                .settingsFooter()
            }
            .disabled(externalLocked)
        }

        Section {
            LabeledContent {
                if monitor.state == .checking && !localReady { ProgressView() }
            } label: {
                Label {
                    Text(localReady ? "本地自动化就绪" : headline(monitor))
                } icon: {
                    if localReady {
                        Image(systemName: "iphone").foregroundStyle(.secondary)
                    } else {
                        Image(systemName: monitor.isWorking ? "checkmark.circle.fill" : monitor.state == .noAnswer ? "exclamationmark.triangle.fill" : "circle.dashed")
                            .foregroundStyle(monitor.isWorking ? Color.green : monitor.state == .noAnswer ? Color.orange : Color.secondary)
                    }
                }
            }
            .accessibilityIdentifier("loopback.check")
        } header: {
            Group {
                Text(chosen == nil ? LocalizedStringKey("检查") : LocalizedStringKey("3. 检查"))
            }
            .settingsHeader()
        } footer: {
            Group {
                if model.servicesSilent, monitor.isWorking {
                    Text("loopback 已经开了，但这部 iPhone 还没通过它应答。把 \(chosen?.name ?? "你的 App") 关掉再打开，然后重新配对。")
                } else if monitor.isWorking {
                    Text("已连通，此步骤已完成。")
                } else if let localTrouble {
                    Text(verbatim: localTrouble.text)
                } else if localReady {
                    Text("本地连接当前不可用。")
                } else if monitor.proxyAnswers {
                    // A proxy took 10.7.0.1 for itself: its setting is the fix, whichever app was picked.
                    Text(LoopbackMonitor.proxyHint)
                } else if let chosen {
                    Text("还没有。先把第 2 步在 \(chosen.name) 里做完再回来，这里会自己变绿。")
                } else {
                    Text("请先选择一个 App。")
                }
            }
            .settingsFooter()
        }

        // Settings keeps the shortcut on the same page (the owner's rule, Nov 19 2026); the start flow
        // walks through it on the next page.
        if !hero { CellularShortcutSection() }

        // Poki's own connection is no longer offered (the owner, Nov 19 2026). Only an iPhone that
        // still uses it from before sees its state, and the way to the proxy app.
        if model.tunnel.available {
            Section {
                switch model.tunnel.state {
                case .connecting:
                    LabeledContent("内置连接") { ProgressView() }
                    Button("断开连接", role: .destructive) { model.tunnel.disconnect() }.disabled(connectionLocked)
                case .connected:
                    LabeledContent("内置连接", value: AppLocalization.text(LocalizedStringResource("已连接")))
                    Button("断开内置本地连接") { model.tunnel.disconnect() }.disabled(connectionLocked)
                case .disconnecting:
                    LabeledContent("内置连接") { ProgressView() }
                case .failed(let message) where model.setup.loopback == .builtIn && !monitor.isWorking && !localReady:
                    Label(Issue.localizedProblem(message), systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                case .failed, .off, .unavailable:
                    Button("开启内置本地连接") {
                        model.chooseConnection(.builtIn)
                        Task { try? await model.tunnel.connect(); model.loopback.check() }
                    }
                    .disabled(connectionLocked)
                }
                Button("使用当前 VPN") { model.chooseConnection(.proxy) }.disabled(connectionLocked)
            } header: {
                Group {
                    Text("其他方式")
                }
                .settingsHeader()
            } footer: {
                Group {
                    if model.connectionInUse { Text("先完成配对，再改动本地连接。") }
                }
                .settingsFooter()
            }
        }
    }

    /// The apps on this iPhone, then LocalDevVPN, and the chosen one whatever it is. The rest come with
    /// Show All Apps, so a new person sees two or three rows, not ten.
    private func listed(chosen: LoopbackChoice?) -> [LoopbackChoice] {
        let all = LoopbackChoice.all
        let installed = all.filter(\.isInstalled)
        let rest = all.filter { !$0.isInstalled && $0.id != LoopbackChoice.free.id }
        if showsAll { return installed + [LoopbackChoice.free] + rest }
        var out = installed + [LoopbackChoice.free]
        if let chosen, !out.contains(where: { $0.id == chosen.id }) { out.append(chosen) }
        return out
    }

    private func choiceRow(_ choice: LoopbackChoice, chosen: Bool) -> some View {
        HStack(spacing: 12) {
            // The app's own icon, the size and corners of Settings' app rows.
            Image("Proxy-\(choice.id)")
                .resizable()
                .frame(width: 29, height: 29)
                .clipShape(.rect(cornerRadius: 6.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(Color(.separator), lineWidth: 0.5))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: choice.name).foregroundStyle(Color(.label))
                if choice.isInstalled {
                    Text("在此 iPhone 上").font(.allo(.footnote)).foregroundStyle(Color(.secondaryLabel))
                } else if choice.id == LoopbackChoice.free.id {
                    Text("App Store 免费提供").font(.allo(.footnote)).foregroundStyle(Color(.secondaryLabel))
                }
            }
            Spacer()
            if chosen { Image(systemName: "checkmark").font(.allo(.body, .bold)).foregroundStyle(.tint) }
        }
        .contentShape(.rect)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private func actions(_ choice: LoopbackChoice) -> some View {
        switch choice.install {
        case .url(let url):
            Button(choice.id == "surge" ? LocalizedStringKey("安装模块") : LocalizedStringKey("安装插件")) { start(); UIApplication.shared.open(url) }
        case .appStore(let url):
            Button("获取 LocalDevVPN") { start(); UIApplication.shared.open(url) }
        case .toggle:
            Button("打开 \(choice.name)") { start(); open(choice) }
        case .snippet(let line):
            Text(verbatim: line).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                start(); UIPasteboard.general.string = line; copied = true
            }
            Button("打开 \(choice.name)") { open(choice) }
        }
    }

    private func pick(_ choice: LoopbackChoice) {
        copied = false
        // The full list folds back once one is picked, so its steps come up right under it.
        withAnimation { showsAll = false }
        if model.setup.loopback != .proxy { model.chooseConnection(.proxy) }
        guard model.setup.loopback == .proxy else { return }
        model.setup.proxyApp = choice.id
    }

    /// The owner goes to the app: the Live Activity keeps the step while they are away.
    private func start() { model.guide(.loopback) }

    private func open(_ choice: LoopbackChoice) {
        if let url = URL(string: "\(choice.scheme)://") { UIApplication.shared.open(url) }
    }

    private var connectionLocked: Bool { model.connectionInUse || model.tunnel.busy }
    private var externalLocked: Bool { model.setup.loopback != .proxy && connectionLocked }

    private func headline(_ monitor: LoopbackMonitor) -> LocalizedStringKey {
        switch monitor.state {
        case .working: "Loopback 已开"
        case .noAnswer: "隧道开了，没应答"
        case .checking: "检查中…"
        case .off: "关"
        }
    }
}

/// The live loopback check, one row.
private struct LoopbackStatusRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let working = model.loopback.isWorking
        LabeledContent("Loopback") {
            Text(model.loopback.text)
                .foregroundStyle(working ? Color.green : Color.secondary)
        }
        .onAppear { model.loopback.resume() }
    }
}

// MARK: 4, pairing

private struct PairingPage: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var importError: String?
    @State private var scanning = false

    struct MainAction {
        var title: LocalizedStringKey
        var run: @MainActor (AppModel) -> Void
    }

    /// The pairing page's own main button.
    @MainActor static func mainAction(_ model: AppModel) -> MainAction? {
        switch model.pairing {
        case .pin?: return MainAction(title: "Open Settings") { openSettings($0, for: .pairing) }
        case .advertising?: return nil
        case .failed?: return MainAction(title: "再试一次") { pair($0) }
        default:
            guard SetupStep.onDevicePairing else { return nil }
            if model.pairingTrouble != nil { return MainAction(title: "重新配对") { pair($0) } }
            if model.pairingPath == nil { return MainAction(title: "开始配对") { pair($0) } }
            return nil
        }
    }

    @MainActor static func pair(_ model: AppModel) {
        Task { if await model.startPairing() { openSettings(model, for: .pairing) } }
    }

    var body: some View {
        switch model.pairing {
        case .pin(let pin)?:
            Section {
                Text(verbatim: pin.count == 6 ? "\(pin.prefix(3)) \(pin.suffix(3))" : pin)
                    .font(.alloRounded(.largeTitle, .bold)).monospacedDigit()
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .accessibilityLabel(Text(verbatim: pin.map(String.init).joined(separator: " ")))
            } header: {
                Group {
                    Text("配对码")
                }
                .settingsHeader()
            } footer: {
                Group {
                    Text("在“设置”中输入此配对码。")
                }
                .settingsFooter()
            }
            Section { Button("取消配对", role: .destructive) { model.cancelPairing() } }
        case .advertising?:
            Section {
                Label("等设置。到那里点「与 Poki 配对」。", systemImage: "dot.radiowaves.left.and.right")
                    .symbolEffect(.pulse, options: .repeating)
                Label("打开「设置 › 隐私与安全性 › 开发者模式」。", systemImage: "1.circle").font(.allo(.subheadline))
                Label("点「与 Poki 配对」，输入 Poki 给的配对码。", systemImage: "2.circle").font(.allo(.subheadline))
            }
            Section {
                Button("打开“设置”", systemImage: "gear") { openSettings(model, for: .pairing) }
                Button("取消配对", role: .destructive) { model.cancelPairing() }
            }
        case .failed(let why)?:
            Section { Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        default:
            if let trouble = model.pairingTrouble {
                Section {
                    Label(AppLocalization.text(LocalizedStringResource("手机不再接受这个配对了：\(trouble)")), systemImage: "exclamationmark.triangle")
                } footer: {
                    Group {
                        Text(SetupStep.onDevicePairing ? "这种情况出现在恢复备份、重置定位与隐私，或手机忘了 Poki 之后。重新配对一次，旧钥匙就被替换。" : "这种情况出现在恢复备份、重置定位与隐私，或手机忘了 Poki 之后。到电脑上的 Poki Setup 重新配对，把新文件发过来，旧钥匙就被替换。")
                    }
                    .settingsFooter()
                }
            } else if model.pairingPath != nil {
                Section {
                    Label("配对文件已保存", systemImage: "link")
                    if let verifiedAt = model.pairingVerifiedAt {
                        Label(AppLocalization.text(LocalizedStringResource("Paired. The phone accepted it at \(verifiedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(AppLocalization.locale))).")), systemImage: "checkmark.seal.fill")
                    } else {
                        Label("尚未验证", systemImage: "clock.fill").foregroundStyle(.secondary)
                    }
                }
            } else if SetupStep.onDevicePairing {
                Section {
                    Label("连接 Wi-Fi，点「开始配对」。弹出本地网络权限时允许。", systemImage: "1.circle").font(.allo(.subheadline))
                    Label("Poki 会打开设置主页。进入「隐私与安全性 › 开发者模式」，点「与 Poki 配对」。", systemImage: "2.circle").font(.allo(.subheadline))
                    Label("输入 Poki 显示的配对码。如果设置里没看到，就回到这里读码。", systemImage: "3.circle").font(.allo(.subheadline))
                } header: {
                    Group {
     Text("操作方法") 
                    }
                    .settingsHeader()
                }
            } else {
                Section {
                    Label("在这部 iPhone 上直接配对需要 iOS 27；这台跑的是 iOS \(UIDevice.current.systemVersion)。改用电脑配对。", systemImage: "1.circle").font(.allo(.subheadline))
                    Label("在 Mac 或 PC 上打开 **Poki Setup**，用数据线连接这部 iPhone，点 **配对**。iPhone 上弹出时点 **信任**。", systemImage: "2.circle")
                    Label("把配对文件送到这里：点下面的 **扫描配对码**（或用相机扫 Poki Setup 的码）、AirDrop 到这部 iPhone 并用 Poki 打开，或点下面的 **导入配对文件**。", systemImage: "3.circle")
                } header: {
                    Group {
                        Text("操作方法")
                    }
                    .settingsHeader()
                } footer: {
                    Group {
                        Text("还没有 Poki Setup？任何 lockdown 配对文件都行：pymobiledevice3、jitterbugpair、StikPair 都能生成。")
                    }
                    .settingsFooter()
                }
            }
        }
        if let action = Self.mainAction(model) {
            Section { Button(action.title) { action.run(model) }.bold() }
        }
        if let note = model.pairingNote {
            Section { Text(note).font(.allo(.footnote)) }
        }
        Section {
            if PairingScanner.available {
                Button("扫描配对码", systemImage: "qrcode.viewfinder") { scanning = true }
            }
            Button("导入配对文件", systemImage: "doc.badge.plus") { importing = true }
            if SetupStep.onDevicePairing && model.pairing == nil && model.pairingTrouble == nil && model.pairingPath != nil {
                Button("重新配对", systemImage: "arrow.triangle.2.circlepath") { Self.pair(model) }
            }
        } header: {
            Group {
                Text("其他方式")
            }
            .settingsHeader()
        } footer: {
            Group {
                if let importError { Text(importError).foregroundStyle(.red) }
            }
            .settingsFooter()
        }
        .sheet(isPresented: $scanning) { PairingScannerSheet().outsideStartFlow().liftModal() }
        // Poki Setup on a computer may be writing the file into Poki right now.
        .task { while !Task.isCancelled { model.lookForHandedPairing(); try? await Task.sleep(for: .seconds(3)) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .xml, .data]) { result in
            do { try model.importPairingFile(from: result.get()); importError = nil }
            catch { importError = AppLocalization.text(LocalizedStringResource("配对文件不对：\(error.localizedDescription)")) }
        }
        Section {
            diskImage
        } header: {
            Group {
                Text("开发者磁盘映像")
            }
            .settingsHeader()
        }
    }

    @ViewBuilder private var diskImage: some View {
        switch model.diskImage.state {
        case .ready:
            LabeledContent("状态", value: AppLocalization.text(LocalizedStringResource("就绪")))
        case .downloaded:
            LabeledContent("状态", value: AppLocalization.text(LocalizedStringResource("已下载")))
        case .downloading(let step):
            LabeledContent("下载中") { HStack { Text(verbatim: "\(step)"); ProgressView() } }
        case .missing:
            if model.diskImage.isChecking {
                LabeledContent("状态") { HStack { Text("正在检查…").foregroundStyle(.secondary); ProgressView() } }
            } else {
                Button("下载开发者磁盘映像") { Task { await model.diskImage.download() } }
            }
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            Button("重新下载") { Task { await model.diskImage.download() } }
        }
    }
}

// MARK: 6, background

/// Stay On in Background, one section: location set to Always, and Live Activities.
struct BackgroundPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let background = model.background
        Section {
            Button(action: location) {
                SettingsRow(title: "位置", symbol: "location", value: locationValue,
                            warns: background.allowed && !background.always || background.denied,
                            valueIsAction: background.authorization == .notDetermined,
                            accessory: background.always ? .done : nil)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("background.location")
            Button { if !model.activitiesEnabled { openSettings(model, for: .background) } } label: {
                SettingsRow(title: "实时活动", symbol: "platter.filled.bottom.iphone",
                            value: model.activitiesEnabled ? nil : AppLocalization.text(LocalizedStringResource("关")),
                            warns: !model.activitiesEnabled, accessory: model.activitiesEnabled ? .done : nil)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("background.activities")
        } footer: {
            Group {
                if background.authorization != .notDetermined, !background.always {
                    Text("到设置里把位置改成「始终」来完成这一步。Poki 从不记录你的位置。")
                } else {
                    Text("Poki 从不记录你的位置。")
                }
            }
            .settingsFooter()
        }
    }

    private var locationValue: String? {
        let background = model.background
        if background.always { return nil }
        if background.authorization == .notDetermined { return AppLocalization.text(LocalizedStringResource("允许")) }
        if background.denied { return AppLocalization.text(LocalizedStringResource("关")) }
        return AppLocalization.text(LocalizedStringResource("使用期间"))
    }

    private func location() {
        let background = model.background
        if background.always { return }
        if background.authorization == .notDetermined { background.requestPermission() } else { openSettings(model, for: .background) }
    }
}

// MARK: Checklist

/// Setup as one checklist: everything Poki needs to run on this iPhone, each with a tick or what is
/// wrong, and a tap opens its fix. It is on the Chats page (the steps still open) and in the Poki tab.
struct SetupChecklist: View {
    @Environment(AppModel.self) private var model
    @Environment(\.pokiDetailsOpen) private var detailsOpen

    var body: some View {
        List {
            Section {
                ForEach(SetupStep.shown) { step in
                    NavigationLink(value: step) { SetupStepRow(step: step) }
                }
            } footer: {
                Group {
                    Text(model.setupReadyForUse ? "Poki 需要的都齐了。" : "agent 或聊天要用这部 iPhone，每一项都得打上勾。手机能自己检查的项会自己打勾。")
                }
                .settingsFooter()
            }
            SigningSection()
            Section {
                SetupGuideMe()
            } footer: {
                Group {
                    Text("按顺序逐项过一遍。随时可以关掉，之后从这份列表接着来。")
                }
                .settingsFooter()
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(AppLocalization.text("设置"))
        .onAppear { model.loopback.resume() }
        .background(EmptyView().sheet(isPresented: Binding(get: { model.signer.needsCodeSheet && !detailsOpen }, set: { model.signer.needsCodeSheet = $0 })) { VerificationCodeSheet().liftModal() })
    }
}

/// One item: its symbol, its name, and Done or what is wrong.
struct SetupStepRow: View {
    @Environment(AppModel.self) private var model
    var step: SetupStep

    var body: some View {
        let done = model.stepReadyForUse(step)
        LabeledContent {
            if step == .loopback && !model.loopback.isWorking && (model.hasOpenInProcessSession || model.canStartTasks || model.mountedImageStandsIn) {
                Text("本机自动化可用").foregroundStyle(.secondary)
            } else if step == .loopback && model.loopback.state == .checking && model.setup.loopback != .none {
                Text("正在检查…").foregroundStyle(.secondary)
            } else if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel(Text("已完成"))
            } else {
                Text(problem).foregroundStyle(.orange)
            }
        } label: {
            Label(step.pageTitle, systemImage: step.symbol)
        }
    }

    private var problem: String {
        switch step {
        case .loopback:
            if model.loopback.state == .noAnswer { return AppLocalization.text(LocalizedStringResource("无应答")) }
            return model.setup.loopback == .none ? AppLocalization.text(LocalizedStringResource("未完成")) : AppLocalization.text(LocalizedStringResource("关"))
        case .pairing:
            if model.pairingTrouble != nil { return AppLocalization.text(LocalizedStringResource("重新配对")) }
            if model.diskImage.isChecking { return AppLocalization.text(LocalizedStringResource("检查中…")) }
            if model.pairingPath != nil, !model.diskImage.hasFiles { return AppLocalization.text(LocalizedStringResource("下载中")) }
            return AppLocalization.text(LocalizedStringResource("未完成"))
        default: return AppLocalization.text(LocalizedStringResource("未完成"))
        }
    }
}

/// One item's page: what it is for, how to do it, and its check or switch.
struct SetupStepPage: View {
    @Environment(AppModel.self) private var model
    var step: SetupStep
    /// A page of the start flow (`StartRoute`): the step's symbol, name and one line on top in place of
    /// the status row, and the flow's buttons at the bottom doing what Open Settings did.
    var hero = false

    var body: some View {
        switch step {
        case .runner, .developerMode, .automation: formPage
        default: cardPage
        }
    }

    /// The steps the phone can't check: a native form with the steps, Open Settings and the switch.
    private var formPage: some View {
        Form {
            if hero {
                StartHero(symbol: step.symbol, title: step.rowTitle, line: step.pageSummary, done: model.stepReadyForUse(step))
            } else {
            Section {
                LabeledContent {
                    Text(model.isDone(step) ? "已完成" : "未完成").foregroundStyle(model.isDone(step) ? Color.green : Color.orange)
                } label: {
                    // "状态", not the step's name: the page's title already says it (the owner,
                    // Nov 20 2026: say each thing once).
                    Label("状态", systemImage: step.symbol)
                }
            } footer: {
                Group {
                    Text(step.pageSummary)
                }
                .settingsFooter()
            }
            }
            Section {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                    Label { Text(LocalizedStringKey(line)) } icon: { Image(systemName: "\(i + 1).circle") }.font(.allo(.subheadline))
                }
            } header: {
                Group {
     Text("操作方法") 
                }
                .settingsHeader()
            }
            Section {
                if !hero { Button("打开“设置”", systemImage: "gear") { openSettings(model, for: step) } }
                Toggle(confirmTitle, isOn: confirmBinding)
            } footer: {
                Group {
                    Text("这一项 iOS 不让 Poki 检查，做完了把开关打开。")
                }
                .settingsFooter()
            }
        }
        // The step's name as Connection and the welcome list it (the owner, Nov 20 2026: one name each).
        .navigationTitle(hero ? Text(verbatim: "") : Text(step.rowTitle))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.loopback.resume() }
    }

    private var lines: [String] {
        switch step {
        case .runner: [
            "用安装 Poki 的同一套工具和 Apple ID 安装 **Poki Runner**（poki-runner-unsigned.ipa）.",
            "打开「设置 › 通用 › VPN 与设备管理」，点你的 Apple ID，再点「信任」。",
            "别自己去开 Poki Runner。需要这部 iPhone 时，Poki 会启动它。",
        ]
        case .developerMode: [
            SetupStep.inProcess ? "打开「设置 › 隐私与安全性 › 开发者模式」。" : "打开「设置 › 隐私与安全性 › 开发者模式」。Poki Runner 装好后它才出现。",
            "打开开发者模式，然后点「重启」。",
            "重启后解锁这部 iPhone，点「打开」。",
        ]
        default: [
            "打开「设置 › 开发者」。开发者模式打开后它才出现。",
            "打开「启用 UI 自动化」。",
        ]
        }
    }

    private var confirmTitle: LocalizedStringKey {
        switch step {
        case .runner: "Poki Runner 已装好并信任"
        case .developerMode: "开发者模式已打开"
        default: "UI 自动化已打开"
        }
    }

    private var confirmBinding: Binding<Bool> {
        switch step {
        case .runner: binding(\.runnerInstalled)
        case .developerMode: binding(\.developerMode)
        default: binding(\.uiAutomation)
        }
    }

    /// Loopback, pairing and background: the same native form, with their live sections.
    private var cardPage: some View {
        Form {
            if hero {
                StartHero(symbol: step.symbol, title: step.rowTitle, line: step.pageSummary,
                          done: model.stepReadyForUse(step))
            } else {
            Section {
                LabeledContent {
                    if step == .loopback && model.loopback.state == .checking && model.setup.loopback != .none {
                        Text("正在检查…").foregroundStyle(.secondary)
                    } else {
                        Text(model.stepReadyForUse(step) ? "已完成" : "未完成").foregroundStyle(model.stepReadyForUse(step) ? Color.green : Color.orange)
                    }
                } label: {
                    // "状态", not the step's name: the page's title already says it (the owner,
                    // Nov 20 2026: say each thing once).
                    Label("状态", systemImage: step.symbol)
                }
            } footer: {
                Group {
                    Text(step.pageSummary)
                }
                .settingsFooter()
            }
            }
            // The loopback's page offers the cellular shortcut itself (LoopbackPage, the owner's rule).
            content
        }
        // The step's name as Connection and the welcome list it (the owner, Nov 20 2026: one name each).
        .navigationTitle(hero ? Text(verbatim: "") : Text(step.rowTitle))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            model.loopback.resume()
            reconnectBuiltInIfNeeded(model, for: step)
        }
        .onDisappear { if step == .pairing { model.leftPairing() } }
    }

    private func binding(_ key: WritableKeyPath<SetupState, Bool>) -> Binding<Bool> {
        Binding(get: { model.setup[keyPath: key] }, set: { model.setup[keyPath: key] = $0 })
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .runner:
            InstructionsCard(lines: [
                "用安装 Poki 的同一套工具和 Apple ID 安装 **Poki Runner**（poki-runner-unsigned.ipa）.",
                "打开「设置 › 通用 › VPN 与设备管理」，点你的 Apple ID，再点「信任」。",
                "别自己去开 Poki Runner。需要这部 iPhone 时，Poki 会启动它。",
            ])
            ConfirmCard(step: .runner, title: "Poki Runner is installed and trusted", isOn: binding(\.runnerInstalled))
        case .developerMode:
            InstructionsCard(lines: [
                SetupStep.inProcess ? "打开「设置 › 隐私与安全性 › 开发者模式」。" : "打开「设置 › 隐私与安全性 › 开发者模式」。Poki Runner 装好后它才出现。",
                "打开开发者模式，然后点「重启」。",
                "重启后解锁这部 iPhone，点「打开」。",
            ])
            ConfirmCard(step: .developerMode, title: "开发者模式已打开", isOn: binding(\.developerMode))
        case .loopback: LoopbackPage(hero: hero)
        case .pairing: PairingPage()
        case .automation:
            InstructionsCard(lines: [
                "打开「设置 › 开发者」。开发者模式打开后它才出现。",
                "打开「启用 UI 自动化」。",
            ])
            ConfirmCard(step: .automation, title: "UI 自动化已打开", isOn: binding(\.uiAutomation))
        case .background: BackgroundPage()
        }
    }
}
