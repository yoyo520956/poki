import SwiftUI

/// 目标模式的入口小圆钮：看门狗被目标模式 arm 时点亮为靶心。
struct GoalModeBarButton: View {
    var armed: Bool
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            Image(systemName: armed ? "bullseye" : "target")
                .font(.allo(.title3, .semibold))
                .foregroundStyle(armed ? Color.orange : Color(.label).opacity(0.55))
                .frame(width: 36, height: 36)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.goalmode.open")
        .accessibilityLabel(Text(armed ? "目标模式运行中" : "目标模式"))
        .accessibilityShowsLargeContentViewer {
            Label(armed ? "目标模式运行中" : "目标模式",
                  systemImage: armed ? "bullseye" : "target")
        }
    }
}

/// 目标模式面板：选 App（名称 / bundle id，可留空）、目标（必填）、催续间隔，
/// 启动后 controller 分两阶段推进，规划确认按钮在规划阶段出现。
struct GoalModeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let controller: GoalModeController

    @State private var app = ""
    @State private var objective = ""
    @State private var interval: Double = TaskWatchdog.intervalChoices.contains(5.0) ? 5.0 : TaskWatchdog.intervalChoices.first ?? 5.0

    var body: some View {
        NavigationStack {
            Form {
                // 运行状态放最顶：打开面板就知道 AI 干到哪一步，不用滚到底部。
                if controller.running {
                    Section("运行状态") {
                        HStack {
                            Text("阶段")
                            Spacer()
                            Text(statusLine).foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("已催")
                            Spacer()
                            Text("\(controller.watchdogTicks) 次").foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("已推进")
                            Spacer()
                            Text("\(controller.rounds) 轮").foregroundStyle(.secondary)
                        }
                    }
                }

                // 目标和启动按钮同区：不必滚到底才按得到启动。
                Section {
                    TextField("要达成的目标（必填）", text: $objective, axis: .vertical)
                        .lineLimit(1...4)
                    Button {
                        start()
                    } label: {
                        Label("启动目标模式", systemImage: "play.fill")
                    }
                    .disabled(objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.running)
                } header: {
                    Text("目标")
                } footer: {
                    Text("AI 先只出 3-8 步计划等你确认，确认后才逐条动屏幕、每步写下证据，全部完成以【目标完成】收尾。")
                }

                Section {
                    NavigationLink {
                        AppPickerSheet { picked in app = picked }
                    } label: {
                        HStack {
                            Text("应用")
                            Spacer()
                            Text(app.isEmpty ? "由 AI 自己决定" : app)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } header: {
                    Text("应用")
                } footer: {
                    Text("点进去选常用应用或填 bundle id；留空则 AI 按目标自己挑。")
                }

                Section {
                    Picker("每隔多久催一次", selection: $interval) {
                        ForEach(TaskWatchdog.intervalChoices, id: \.self) { choice in
                            Text("\(choice, specifier: "%.0f") 秒").tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("催续间隔")
                } footer: {
                    Text("AI 停下不动超过这个间隔，看门狗就催它接着干；目标没有亲眼证实达成之前不会停。")
                }

                // 运行中才有：确认 / 停止，放最后因为不常用。
                if controller.running {
                    Section {
                        if controller.phase == .planning {
                            Button {
                                confirmed()
                            } label: {
                                Label("规划已确认，开始执行", systemImage: "arrow.right.circle.fill")
                            }
                        }
                        Button(role: .destructive) {
                            stopped()
                        } label: {
                            Label("停止目标模式", systemImage: "stop.fill")
                        }
                    } footer: {
                        Text(controller.phase == .planning
                             ? "计划出来后，先核对再开始动屏幕。"
                             : "手动停止后看门狗停表；已写下的证据还留在对话里。")
                    }
                }
            }
            .navigationTitle("目标模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var statusLine: String {
        guard controller.running else { return "未启动" }
        switch controller.phase {
        case .planning: return "规划中，等确认"
        case .executing: return "执行中"
        }
    }

    private func start() {
        controller.begin(spec: GoalSpec(
            app: app.trimmingCharacters(in: .whitespacesAndNewlines),
            objective: objective.trimmingCharacters(in: .whitespacesAndNewlines),
            interval: interval))
        dismiss()
    }

    private func confirmed() {
        controller.planningConfirmed()
        dismiss()
    }

    private func stopped() {
        controller.stop()
        dismiss()
    }
}