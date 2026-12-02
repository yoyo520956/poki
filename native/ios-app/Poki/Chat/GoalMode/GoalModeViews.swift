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
    @State private var interval: Double = 1
    @State private var refresh = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("App 名称 / bundle id", text: $app)
                } header: {
                    Text("应用")
                } footer: {
                    Text("留空 = 由 AI 自己决定在哪个应用里完成；填了名称或 bundle id，AI 会先启动它。完整的已装应用列表下一轮补上。")
                }

                Section {
                    TextField("要达成的目标（必填）", text: $objective, axis: .vertical)
                        .lineLimit(1...4)
                } header: {
                    Text("目标")
                } footer: {
                    Text("AI 先只出 3-8 步计划等你确认，确认后才逐条动屏幕、每步写下证据，全部完成以【目标完成】收尾。")
                }

                Section("催续间隔") {
                    Picker("每隔多久催一次", selection: $interval) {
                        ForEach(TaskWatchdog.intervalChoices, id: \.self) { choice in
                            Text("\(choice, specifier: "%.0f") 秒").tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    HStack {
                        Text("阶段")
                        Spacer()
                        Text(statusLine).foregroundStyle(.secondary)
                    }
                    Text("已催 \(controller.watchdogTicks) 次").foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        controller.begin(spec: GoalSpec(
                            app: app.trimmingCharacters(in: .whitespacesAndNewlines),
                            objective: objective.trimmingCharacters(in: .whitespacesAndNewlines),
                            interval: interval))
                        refresh += 1
                        dismiss()
                    } label: {
                        Label("启动目标模式", systemImage: "play.fill")
                    }
                    .disabled(objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if controller.phase == .planning, controller.running {
                        Button {
                            controller.planningConfirmed()
                            refresh += 1
                            dismiss()
                        } label: {
                            Label("规划已确认，开始执行", systemImage: "arrow.right.circle.fill")
                        }
                    }

                    if controller.running {
                        Button(role: .destructive) {
                            controller.stop()
                            refresh += 1
                            dismiss()
                        } label: {
                            Label("停止目标模式", systemImage: "stop.fill")
                        }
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
}