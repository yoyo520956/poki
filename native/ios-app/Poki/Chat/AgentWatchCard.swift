import SwiftUI
import UIKit

/// 「AI 正在控制屏幕」实时监视卡：轮询 owner 视角截图，把 agent 最近一次点击的位置
/// 用脉冲光环标在屏幕上（坐标从 step 摘要解析，见 AppModel.lastTapPoint）。
/// 任务进行时挂在聊天流顶部：用户不用切到被控 app 也能看见它点了哪、在干嘛。
struct AgentWatchCard: View {
    @Environment(AppModel.self) private var model

    @State private var shot: UIImage?
    @State private var ring = false

    private let pollInterval: UInt64 = 1_000_000_000

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 头部：状态 + 最近一步在做什么。
            HStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.body.weight(.bold))
                    .foregroundStyle(GoalTint.executing)
                Text("AI 正在控制屏幕")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if let step = model.recentSteps.last {
                    Text(step.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            // 屏幕区：截图按自身比例铺开，点击点以光环脉冲提醒。
            ZStack {
                if let shot {
                    Image(uiImage: shot)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                    if let point = normalizedPoint {
                        let size = CGSize(width: ring ? 46 : 26, height: ring ? 46 : 26)
                        Circle()
                            .stroke(GoalTint.executing.opacity(ring ? 0.15 : 0.45),
                                    lineWidth: ring ? 3 : 2)
                            .frame(width: size.width, height: size.height)
                            .position(point)
                            .animation(.easeOut(duration: 0.45), value: ring)
                        Circle()
                            .fill(GoalTint.executing.opacity(0.9))
                            .frame(width: 8, height: 8)
                            .position(point)
                    }
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemFill))
                        VStack(spacing: 6) {
                            Image(systemName: "eyes")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("正在获取屏幕…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .aspectRatio(screenAspect, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(.separator), lineWidth: 0.5))
        }
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(.separator), lineWidth: 0.5))
        .task {
            while !Task.isCancelled {
                if let fresh = try? await model.ownerShot(), fresh != shot?.pngData() {
                    withAnimation(.easeIn(duration: 0.15)) { shot = UIImage(data: fresh) }
                }
                try? await Task.sleep(nanoseconds: pollInterval)
            }
        }
        .onChange(of: model.lastTapPoint) { _, _ in
            ring = true
            Task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                if !Task.isCancelled { ring = false }
            }
        }
    }

    /// 上一次点击的屏幕点换算成截图坐标系里的位置（x/y 比例不变，位置直接用截图宽高）。
    private var normalizedPoint: CGPoint? {
        guard let tap = model.lastTapPoint, let shot else { return nil }
        let screen = UIScreen.main.bounds.size
        let fx = screen.width > 0 ? tap.x / screen.width : 0
        let fy = screen.height > 0 ? tap.y / screen.height : 0
        return CGPoint(x: shot.size.width * fx, y: shot.size.height * fy)
    }

    private var screenAspect: CGFloat {
        guard let shot, shot.size.height > 0 else { return 9.0 / 19.5 }
        return shot.size.width / shot.size.height
    }
}