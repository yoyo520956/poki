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

    /// 看门狗的 arm 状态：无感启动（不经面板）时面板也要显示运行态。
    var watchdogArmed: Bool { watchdog.armed }

    /// 启动目标模式：发 kickoff 一条 synthetic 消息，直接进入执行态并 arm 看门狗。
    /// 全自动契约：agent 自己出计划、自己往下执行，不等人确认；看门狗只在它卡住时催。
    func begin(spec: GoalSpec) {
        self.spec = spec
        phase = .executing
        rounds = 0
        stalls = 0
        running = true
        send(GoalPrompts.kickoff(spec: spec))
        armWatchdog()
    }

    /// 手动停止目标模式：disarm 看门狗（正常收尾由 agent 发【目标完成】，看门狗自动停表）。
    func stop() {
        guard running else { return }
        running = false
        watchdog.disarm()
        rounds = 0
        stalls = 0
    }

    /// 看门狗催文（执行态）：目标没亲眼证实达成前不停，卡住就换办法。
    private func armWatchdog() {
        watchdog.arm(goal: spec.objective, keepAlive: GoalPrompts.keepAlive(spec: spec, reason: "", step: ""), interval: spec.interval)
    }
}