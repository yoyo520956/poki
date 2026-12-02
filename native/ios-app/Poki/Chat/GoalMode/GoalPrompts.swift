import Foundation

/// 目标模式的四段提示词。全部中文，纯文本，不依赖任何模型或 UI。
/// 契约：agent 分两阶段——先只 report_plan，收到「规划已确认」后才逐条 look/do；
/// 每条写下证据，全部确认后 finish_task(success=true) 并汇总证据；完成后第一条
/// 回复以【目标完成】开头（TaskWatchdog 据此停表）。
enum GoalPrompts {
    /// 目标模式启动消息：两阶段契约。spec.app 非空时写明「在 <app> 内完成」，
    /// 留空则写明由 agent 自己决定应用。
    static func kickoff(spec: GoalSpec) -> String {
        let whereLine = spec.app.isEmpty
            ? "由你决定在哪个应用里完成"
            : "在 \(spec.app) 内完成"
        return """
        目标模式启动。

        目标：\(spec.objective)。要求：\(whereLine)。

        请分两个阶段完成：
        1. 规划阶段（现在）：只调用 report_plan 发布 3-8 步计划，每一步用一句可验证的结果来写
        （例如“屏幕上能看到 XX 的当前值”）。不要调用 do、不要动屏幕、不要打开应用。计划发完后停在原地，
        等我下一条消息。
        2. 执行阶段：收到「规划已确认」后，按计划逐条执行：每一步先用 look 看清当前屏幕再动手（do），
        每完成一步就写下你在屏幕上看到的证据（界面原文或数值），并用 currentStep 更新进度。全部步骤完成后，
        确认每一条要求的结果都已被亲眼看到，然后调用 finish_task(success=true)，details 逐条给出证据，
        summary 汇总结果。

        完成后，你的第一条回复必须以【目标完成】开头。
        """
    }

    /// 规划阶段约束：只出 report_plan，禁任何 do / 屏幕动作。作为规划阶段每次催命的文案。
    static func planningGate() -> String {
        """
        规划阶段约束：现在只输出 report_plan（3-8 步，一步一个可验证结果）。禁止任何 do 或改变屏幕的
        动作：不打开应用、不点击、不输入、不滚动。除此之外的话尽量短。
        """
    }

    /// 解除规划约束、开始执行。
    static func planningRelease() -> String {
        """
        规划已确认，计划可行，开始执行：按上面的计划逐条推进，每一步先 look 后 do，每完成一步写下你在屏幕
        上看到的证据，及时更新 currentStep。全部步骤完成并逐一确认后，调用 finish_task(success=true)，
        并在 summary 里汇总证据。
        """
    }

    /// 看门狗每个 tick 的催文：目标没证实达成前不停；有上一轮的 reason / step 时嵌进去。
    static func keepAlive(spec: GoalSpec, reason: String, step: String) -> String {
        var text = "继续，目标还没完成。\n目标：\(spec.objective)。"
        if !spec.app.isEmpty { text += "在 \(spec.app) 内完成。" }
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedReason.isEmpty {
            text += "\n上一轮你停在这里：\(trimmedReason)。换个做法再试，或把下一步推进到能验证的程度。"
        }
        let trimmedStep = step.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedStep.isEmpty {
            text += "\n计划的下一步：\(trimmedStep)。先完成它并写下证据。"
        }
        text += "\n目标没有亲眼证实达成之前不要停；完成了就在回复开头写【目标完成】并调用 finish_task(success=true)。"
        return text
    }
}