import Foundation

/// 目标模式的两个阶段：先只出计划（planning），计划被确认后才动屏幕（executing）。
enum GoalPhase {
    case planning
    case executing
}

/// 一次目标模式的设置：在哪个 app、要达成什么、看门狗多久催一次。
/// `app` 允许留空——空串表示由 agent 自己决定在哪个应用里完成（选择面板走
/// GoalMode/AppPickerSheet.swift，常用应用点选 + bundle id 手输兜底）。
struct GoalSpec {
    var app: String
    var objective: String
    var interval: Double

    init(app: String = "", objective: String, interval: Double = 5) {
        self.app = app
        self.objective = objective
        self.interval = interval
    }
}