import SwiftUI
import UIKit

/// The top bar's thumbnail of the agent's last tap: the owner's screenshot with its ring
/// (GET /screenshot/owner), a short pulse when a new tap lands. Shown while a task runs, which is
/// when the agent is the one tapping the screen.
struct TapChip: View {
    /// A task is under way: the agent is tapping, so its rings are worth showing.
    var active: Bool

    @Environment(AppModel.self) private var model
    @State private var shot: Data?
    @State private var pulse = false

    var body: some View {
        Group {
            if let shot, let image = UIImage(data: shot) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 30, height: 30)
                    .clipShape(Circle())
            } else {
                Image(systemName: "hand.tap")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(.label).opacity(0.55))
                    .frame(width: 30, height: 30)
            }
        }
        .scaleEffect(pulse ? 1.3 : 1)
        .animation(.easeOut(duration: 0.2), value: pulse)
        .task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                if let fresh = try? await model.ownerShot(), fresh != shot {
                    shot = fresh
                    pulse = true
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    pulse = false
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}