import Foundation

/// 目标模式的提示词。全中文，纯文本，不依赖任何模型或 UI。
/// 契约（全自动）：使用者只说一句目标，agent 自己推断应用、自己出计划、不停顿地逐条执行，
/// 每步先 look 再 do 并写下屏幕证据；全部要求都亲眼核实后，以【目标完成】开头收尾并调用
/// finish_task(success=true)——TaskWatchdog 看到【目标完成】才停表。中途卡住自己换办法，不等人。
enum GoalPrompts {
    /// 目标模式启动消息。spec.app 非空时写明「在 <app> 内完成」，留空则写明由 agent 自己选应用。
    static func kickoff(spec: GoalSpec) -> String {
        let whereLine = spec.app.isEmpty
            ? "由你决定用哪个应用"
            : "在 \(spec.app) 内完成"
        return """
        目标模式启动，一句话的目标，接下来全部由你自己跑完，不要停下来等人。

        目标：\(spec.objective)。要求：\(whereLine)。

        怎么做：
        0. 点按纪律：screenshot 上每个列出的元素，在其左上角都有一个带编号的小牌子（文本框蓝、开关绿、
        其余白），报的就是这个编号；点按/输入/长按/滚动一律用编号，不要去读文字里的坐标再在图上找那个框。
        牌子被遮住或编号被截断时，用列表里的 frame 取中心点。能用 open 直达的（网页、app 的 scheme、
        shortcuts://run-shortcut?name=…&input=…）就别一步步点过去；绝不 open 支付/登录/收银页面，除非
        这次目标本身就是那笔购买或登录。
        0b. 键盘纪律：不让虚拟键盘长时间挡屏幕。只有输入步骤才碰输入框；字段已经聚焦就不要再点它，
        直接 type；输入完成后，若下一步不是继续输入同一字段，按「escape」或点键盘上的收起键把它收下去；
        看到键盘先收起再点别的位置。打字后系统会回读字段内容，确认文字到齐了再走下一步。
        1. 先用 report_plan 发一份 3-8 步的计划，一步写一个能验证的结果（例如“屏幕上能看到 XX 的当前值”）。
        2. 计划发完立刻接着干：每一步先用 look 看清屏幕再 do，每完成一步就写下你在屏幕上看到的证据
        （界面原文或数值），并用 currentStep 更新进度。不用等任何人确认，一直往下推。
        3. 卡住了就换一种做法再试，一次不成试第二次；不要停下来问人。确实做不到时，说清卡在哪、
        缺什么条件，然后停下。
        4. 全部步骤完成后，逐条确认要求的结果都亲眼看到过，调用 finish_task(success=true)，details 逐条
        给出证据，summary 汇总结果，回复以【目标完成】开头。

        收尾判据：目标的每一条都有屏幕上的证据。目标没有亲眼证实达成之前不要停。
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
