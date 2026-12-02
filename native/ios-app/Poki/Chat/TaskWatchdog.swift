import SwiftUI

/// A guard on a conversation: while a goal the owner set is not met, it keeps the task going by
/// sending the chat another message on an interval (the shortest is one second), so a run that
/// would stop halfway goes on instead. It ends when the model marks the goal done at the start of
/// an answer, when the owner stops it by hand, or never on its own — the owner asked for a guard
/// that does not give up.
@MainActor
@Observable
final class TaskWatchdog {
    /// What the model writes at the start of its answer when it decides the goal is met.
    static let doneMarker = "【目标完成】"
    /// Seconds between two nudges. One second is allowed: the owner asked for it.
    static let intervalChoices: [Double] = [1, 3, 5, 10, 30]

    private(set) var armed = false
    private(set) var ticks = 0
    private(set) var endedBecause: Ending?

    enum Ending: Equatable { case goal, byHand }

    /// The goal that ends the guard, in the owner's own words.
    var goal = ""
    /// The words every nudge sends. The goal is added to them on its own.
    var keepAlive = "继续，任务还没完成，接着干，不要停下来。"
    /// Seconds between two nudges.
    var interval: Double = 1

    /// Set by the owning chat: a task runs right now, so a nudge waits for the next turn's end.
    var isBusy: () -> Bool = { false }
    /// Set by the owning chat: a question waits for the owner's own words, which a nudge is not.
    var isWaitingForOwner: () -> Bool = { false }
    /// Set by the owning chat: sends a message, as if the owner typed it.
    var send: (String) -> Void = { _ in }
    /// Set by the owning chat: one line in the conversation.
    var note: (String) -> Void = { _ in }

    private var ticker: Task<Void, Never>?

    /// Bind the guard to the conversation that owns it. Called once, from that chat's init.
    func bind(isBusy: @escaping () -> Bool, isWaitingForOwner: @escaping () -> Bool,
              send: @escaping (String) -> Void, note: @escaping (String) -> Void) {
        self.isBusy = isBusy
        self.isWaitingForOwner = isWaitingForOwner
        self.send = send
        self.note = note
    }

    /// Turn the guard on: the goal that ends it, the words each nudge sends, the interval between
    /// nudges. A task that runs right now is left to end on its own first.
    func arm(goal: String, keepAlive: String, interval: Double) {
        self.goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = keepAlive.trimmingCharacters(in: .whitespacesAndNewlines)
        self.keepAlive = typed.isEmpty ? "继续，任务还没完成，接着干，不要停下来。" : typed
        self.interval = interval
        ticks = 0
        endedBecause = nil
        armed = true
        schedule()
    }

    /// Turn the guard off by hand. The task under way keeps running to its own end.
    func disarm() {
        guard armed else { return }
        finish(.byHand)
        note(AppLocalization.text(LocalizedStringResource("目标守护已手动停止。")))
    }

    /// A run just ended on its own: the guard reads the answer, and waits for its next nudge when
    /// the goal is not met. The owner stopping the run calls `disarm` instead.
    func turnDidEnd(lastAnswer: String?) {
        guard armed, !isBusy() else { return }
        if let lastAnswer, lastAnswer.contains(Self.doneMarker) {
            finish(.goal)
            note(AppLocalization.text(LocalizedStringResource("目标已达成，目标守护已自动停止。")))
            return
        }
        schedule()
    }

    private func schedule() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                try? await Task.sleep(for: .seconds(self.interval))
                guard !Task.isCancelled, self.armed, !self.isBusy(), !self.isWaitingForOwner() else { return }
                self.ticks += 1
                self.send(self.nudge())
            }
        }
    }

    /// The words one nudge sends: what the owner wrote, with the goal repeated so the model keeps
    /// it in sight while it works.
    private func nudge() -> String {
        guard !goal.isEmpty else { return keepAlive }
        return "\(keepAlive)\n目标：\(goal)。没完成就继续；完成了就在回复开头写【目标完成】。"
    }

    private func finish(_ because: Ending) {
        armed = false
        endedBecause = because
        ticker?.cancel()
        ticker = nil
    }
}

/// The goal guard's own settings: the goal that ends it, the words every nudge sends, and how
/// often it sends them. Without a goal the guard does not start — the owner is the only other
/// thing that stops it, and an empty goal would never be met.
struct WatchdogSheet: View {
    @Bindable var watchdog: TaskWatchdog

    @Environment(\.dismiss) private var dismiss
    @State private var goal = ""
    @State private var keepAlive = "继续，任务还没完成，接着干，不要停下来。"
    @State private var interval: Double = TaskWatchdog.intervalChoices[0]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("比如：把相册里上周的照片全部加上滤镜", text: $goal, axis: .vertical)
                        .lineLimit(1...4)
                } header: {
                    Text("目标任务")
                } footer: {
                    Text("达成目标，AI 会在回复开头写【目标完成】，守护自动停；没达成就一直催，不会自己停。")
                }
                Section {
                    TextField("每次催续发给 AI 的话", text: $keepAlive, axis: .vertical)
                        .lineLimit(1...3)
                } header: {
                    Text("催续消息")
                }
                Section {
                    Picker("催续间隔", selection: $interval) {
                        ForEach(TaskWatchdog.intervalChoices, id: \.self) { seconds in
                            Text("每 \(Int(seconds)) 秒").tag(seconds)
                        }
                    }
                } header: {
                    Text("多快催一次")
                } footer: {
                    Text("每秒催一次最紧，适合一刻都不能停的任务；任务大时别太密，给 AI 留出干活时间。")
                }
                Section {
                    Button {
                        watchdog.arm(goal: goal, keepAlive: keepAlive, interval: interval)
                        dismiss()
                    } label: {
                        Text("开始守护").frame(maxWidth: .infinity)
                    }
                    .disabled(goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("守护只在这个对话里生效。要它提前停，点输入框上面的「停止守护」，或按停止键结束当前任务。")
                }
            }
            .navigationTitle("目标守护")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

/// The goal guard's own button beside the main button: the timer, filled in while the guard is on.
/// A view of its own, so the conversation's file stays small enough for the compiler.
struct WatchdogOpenButton: View {
    let armed: Bool
    let open: () -> Void

    var body: some View {
        Button {
            open()
        } label: {
            Image(systemName: armed ? "timer.circle.fill" : "timer")
                .font(.body.weight(.semibold))
                .foregroundStyle(armed ? Color.white : Color(.label))
                .frame(width: 32, height: 32)
                .background(armed ? Color.accentColor : Color(.label).opacity(0.12), in: .circle)
                .frame(width: 40, height: 40)
                .contentShape(.interaction, Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// What the goal guard is doing, above the message field: its interval, how many nudges it has
/// sent, and the only way it stops before the goal is met — the owner, by hand.
struct WatchdogStatusBar: View {
    let interval: Double
    let ticks: Int
    let disarm: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "timer.circle.fill").foregroundStyle(Color.accentColor)
            Text("目标守护中：每 \(Int(interval)) 秒催一次，已催 \(ticks) 次")
                .font(.caption).lineLimit(1)
            Spacer(minLength: 4)
            Button {
                disarm()
            } label: {
                Text("停止守护").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.12), in: .capsule)
        .padding(.bottom, 6)
    }
}
