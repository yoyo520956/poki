import SwiftUI

/// 目标模式用的「选应用」一屏：常用应用点一下就有，也能手填 bundle id。
/// 不枚举全机已装应用——那要 LSApplicationWorkspace 私有 API，脆且易被系统改死；
/// 这里用一份常见应用清单 + AppIconStore 的本地化名，覆盖日常够用的场景，其余留手输兜底。
/// 选中后回传的是**显示名**（GoalSpec.app 直接进中文提示词，模型看得懂名字）。
struct AppPickerSheet: View {
    /// 选中回调：传显示名；传空串表示「由 AI 自己决定」。
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    /// 常见应用：bundle id + 兜底名（AppIconStore 查得到本地化名就用它的）。
    private static let common: [(id: String, fallback: String)] = [
        ("com.apple.mobilesafari", "Safari"),
        ("com.apple.Preferences", "设置"),
        ("com.apple.Photos", "照片"),
        ("com.apple.MobileSMS", "信息"),
        ("com.apple.mobilenotes", "备忘录"),
        ("com.apple.mail", "邮件"),
        ("com.apple.Maps", "地图"),
        ("com.apple.Music", "音乐"),
        ("com.apple.reminders", "提醒事项"),
        ("com.apple.camera", "相机"),
        ("com.apple.mobileslideshow", "照片图库"),
        ("com.zhiliaoapp.musically", "抖音"),
        ("com.ss.iphone.ugc.Aweme", "抖音"),
        ("com.tencent.xin", "微信"),
        ("com.tencent.mqq", "QQ"),
        ("com.atebits.Tweetie2", "X"),
        ("com.burbn.instagram", "Instagram"),
        ("com.taobao.taobao4iphone", "淘宝"),
        ("com.jingdong.app.mobile", "京东"),
        ("com.xunmeng.pinduoduo", "拼多多"),
        ("com.sankuai.meituan", "美团"),
        ("com.baidu.search", "百度"),
        ("com.google.ios.youtube", "YouTube"),
        ("com.google.chrome.ios", "Chrome"),
        ("com.netease.cloudmusic", "网易云音乐"),
        ("com.alibaba.android.rimet", "钉钉")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        pick("")
                    } label: {
                        Label("由 AI 自己决定", systemImage: "sparkles")
                            .font(.body.weight(.bold))
                            .foregroundStyle(Color(.label))
                    }
                } footer: {
                    Text("不指定应用时，AI 按目标自己挑合适的应用，看不出来会问你。")
                }

                Section("常用应用") {
                    ForEach(Self.uniqueCommon, id: \.id) { item in
                        Button {
                            pick(displayName(item))
                        } label: {
                            HStack {
                                Text(displayName(item))
                                    .foregroundStyle(Color(.label))
                                Spacer()
                                Text(item.id)
                                    .font(.allo(.caption2))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Section {
                    TextField("输入 bundle id，如 com.apple.Preferences", text: $typed)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("用这个") {
                        pick(typed)
                    }
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("其他应用（bundle id）")
                } footer: {
                    Text("bundle id 填进去后，AI 按它启动；显示名也会一并写进任务说明。")
                }
            }
            .navigationTitle("选择应用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    /// 去重后的常用清单（同 id 只留第一个，显示名取得到本地化名的优先）。
    private static var uniqueCommon: [(id: String, fallback: String)] {
        var seen = Set<String>()
        var out: [(id: String, fallback: String)] = []
        for item in common {
            if seen.contains(item.id) { continue }
            seen.insert(item.id)
            out.append(item)
        }
        return out
    }

    private func displayName(_ item: (id: String, fallback: String)) -> String {
        AppIconStore.name(item.id) ?? item.fallback
    }

    private func pick(_ name: String) {
        onPick(name)
        dismiss()
    }
}