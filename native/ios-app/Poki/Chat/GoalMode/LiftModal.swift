import SwiftUI

/// 全局弹窗「浮起」修饰器：让 sheet 内容从页面背景上物理浮起——
/// 透出毛玻璃、带大投影和大圆角，一眼就能看出「这是压在上一层的东西」，
/// 不会和底页内容糊成一个平面。用法：`.liftModal()` 加在 sheet 内容根视图上。
extension View {
    func liftModal(corner: CGFloat = 24) -> some View {
        self
            .presentationBackground(.clear)
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .compositingGroup()
            .shadow(color: .black.opacity(0.30), radius: 28, x: 0, y: 8)
    }
}

/// 图标胶囊：给功能小图标一个圆角色块底，保证图标和任何背景都有足够对比，
/// 小尺寸下也看得清。用法：`Image(systemName:).iconChip(.blue)` 或包在 label 里。
struct IconChip: ViewModifier {
    var tint: Color
    var pad: CGFloat

    func body(content: Content) -> some View {
        content
            .font(.body.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

extension View {
    func iconChip(_ tint: Color = .accentColor, pad: CGFloat = 0) -> some View {
        modifier(IconChip(tint: tint, pad: pad))
    }
}

/// 全自动目标模式的语义配色：目标=紫、执行=蓝、完成=绿、催续=橙。
/// 图标和状态徽标统一从这取色，去掉灰度图标分不清的问题。
enum GoalTint {
    static let objective = Color.purple
    static let executing = Color.blue
    static let done = Color.green
    static let nudge = Color.orange
}