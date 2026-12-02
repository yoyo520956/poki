import SwiftUI

/// 目标守护（看门狗）的入口小圆钮：armed 时点亮为计时器。
struct WatchdogBarButton: View {
    var armed: Bool
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            Image(systemName: armed ? "timer.circle.fill" : "timer")
                .font(.allo(.title3, .semibold))
                .foregroundStyle(armed ? Color.orange : Color(.label).opacity(0.55))
                .frame(width: 36, height: 36)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.watchdog.open")
        .accessibilityLabel(Text(armed ? "目标守护运行中" : "目标守护"))
        .accessibilityShowsLargeContentViewer {
            Label(armed ? "目标守护运行中" : "目标守护", systemImage: armed ? "timer.circle.fill" : "timer")
        }
    }
}

/// 目标守护设置面板：目标必填、催续文案、催续间隔、启动/停止、当前状态。
struct WatchdogSheet: View {
    @Environment(\.dismiss) private var dismiss
    let watchdog: TaskWatchdog

    @State private var goal = ""
    @State private var keepAlive = "继续，任务还没完成，接着干，不要停下来。"
    @State private var interval: Double = 1
    @State private var refresh = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("要达成的目标（必填）", text: $goal, axis: .vertical)
                        .lineLimit(1...4)
                } header: {
                    Text("目标")
                } footer: {
                    Text("没有目标，看门狗不会启动；只有达成或你手动停，它才停。")
                }

                Section("催续的话") {
                    TextField("每次催 AI 继续说什么", text: $keepAlive, axis: .vertical)
                        .lineLimit(1...3)
                }

                Section("催续间隔") {
                    Picker("每隔多久催一次", selection: $interval) {
                        Text("1 秒").tag(1.0)
                        Text("3 秒").tag(3.0)
                        Text("5 秒").tag(5.0)
                        Text("10 秒").tag(10.0)
                        Text("30 秒").tag(30.0)
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    HStack {
                        Text("状态")
                        Spacer()
                        Text(statusLine).foregroundStyle(.secondary)
                    }
                    Text("已催 \(watchdog.ticks) 次").foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        watchdog.arm(goal: goal, keepAlive: keepAlive, interval: interval)
                        refresh += 1
                        dismiss()
                    } label: {
                        Label("启动目标守护", systemImage: "play.fill")
                    }
                    .disabled(goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if watchdog.armed {
                        Button(role: .destructive) {
                            watchdog.disarm()
                            refresh += 1
                            dismiss()
                        } label: {
                            Label("停止目标守护", systemImage: "stop.fill")
                        }
                    }
                }
            }
            .navigationTitle("目标守护")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var statusLine: String {
        switch watchdog.endedBecause {
        case .goal: return "目标已达成"
        case .byHand: return "已手动停止"
        case .none: return watchdog.armed ? "运行中" : "未启动"
        }
    }
}