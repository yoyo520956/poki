import Foundation
import Observation

/// 目标模式的控制器：把「两阶段提示词」和「看门狗催命」接在一起。它只通过注入的
/// send 闭包发消息（UI 构造时读 ChatModel.send），不直接碰 ChatModel。
/// rounds / stalls 计数字段本轮只做基础计数，不接模型 judge（收割留到下一轮）。
@MainActor
@Observable
final class GoalModeController {
    /// 催命引擎：挂在 ChatModel 上，由 UI 在构造时注入。
    private let watchdog: TaskWatchdog
    /// UI 注入的发消息闭包（ChatModel.send）。
    private let send: (String) -> Void

    private(set) var spec = GoalSpec(objective: "")
    private(set) var phase: GoalPhase = .planning
    private(set) var running = false
    /// 唤醒回合数（MVP：看门狗催命计数；接 judge 后改为按"无证据回合"计）。
    private(set) var rounds = 0
    /// 停滞计数：模型 judge 接入后按"连续无证据回合"递增，MVP 暂恒 0。
    private(set) var stalls = 0

    init(watchdog: TaskWatchdog, send: @escaping @MainActor (String) -> Void) {
        self.watchdog = watchdog
        self.send = send
    }

    /// 看门狗已催次数（面板显示用）。
    var watchdogTicks: Int { watchdog.ticks }

    /// 启动目标模式：发 kickoff + 规划约束两条 synthetic 消息，并 arm 看门狗（planning 阶段
    /// 用规划约束文案催命）。
    func begin(spec: GoalSpec) {
        self.spec = spec
        phase = .planning
        rounds = 0
        stalls = 0
        running = true
        send(GoalPrompts.kickoff(spec: spec))
        send(GoalPrompts.planningGate())
        armWatchdog()
    }

    /// 规划被确认（UI 上的「规划已确认，开始执行"）：解除规划约束，开始执行，
    /// 看门狗换成执行阶段催文（内嵌当前 reason / step）。
    func planningConfirmed() {
        guard running, phase == .planning else { return }
        phase = .executing
        send(GoalPrompts.planningRelease())
        armWatchdog()
    }

    /// 手动停止目标模式：disarm 看门狗。
    func stop() {
        guard running else { return }
        running = false
        watchdog.disarm()
        rounds = 0
        stalls = 0
    }

    /// 阶段感知的看门狗文案：planning 催"只出计划”，executing 催“接着干并给证据”。
    private func armWatchdog() {
        let keepAlive: String
        switch phase {
        case .planning:
            keepAlive = GoalPrompts.planningGate()
        case .executing:
            keepAlive = GoalPrompts.keepAlive(spec: spec, reason: "", step: "")
        }
        watchdog.arm(goal: spec.objective, keepAlive: keepAlive, interval: spec.interval)
    }
}