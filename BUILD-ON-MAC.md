# 在 Mac 上编译带「多 API Key 轮巡」的 Poki

本机（iPhone 上的 iSH Linux）没有 Xcode/Swift 工具链，**无法编译 iOS 应用**，
所以 IPA 必须在 Mac 上生成。下面是从当前源码到 IPA 的最短路径，约 10 分钟。

## 1. 拿源码和补丁

已生成完整补丁（含 3 个新文件）：

```
/var/minis/workspace/poki-keyrotation.patch      # 72K / 1349 行
```

传输方式任选：AirDrop / iCloud Drive / `minis-open` 分享 / scp。

在 Mac 上：

```bash
git clone https://github.com/JosssphZhou/poki.git poki-agent
cd poki-agent
git apply /path/to/poki-keyrotation.patch     # 或 git am
```

补丁内容：修改 6 个文件 + 新增 3 个文件
- `native/ios-app/Poki/Chat/KeyRotation.swift`（新）
- `native/ios-app/Poki/Chat/KeyPoolEditor.swift`（新）
- `native/ios-app/PokiTests/KeyRotationTests.swift`（新）
- `native/ios-app/Poki/Chat/CustomEndpointClient.swift`
- `native/ios-app/Poki/Chat/CustomProviders.swift`
- `native/ios-app/Poki/Chat/PiLoop.swift`
- `native/ios-app/Poki/Chat/ModelCatalog.swift`
- `native/ios-app/Poki/Chat/CustomProviderViews.swift`
- `CHANGELOG.md`、`README.zh-CN.md`

`project.pbxproj` 不在仓库里，工程由 XcodeGen 从 `native/ios-app/project-base.yml`
生成，**新文件无需手动加引用**（`Poki`/`PokiTests` 都是目录级 sources）。

## 2. 装依赖并跑测试（强烈建议先做）

```bash
brew install xcodegen
cd native/ios-app
xcodegen generate            # 生成 Poki.xcodeproj
xcodebuild test \
  -scheme Poki \
  -destination 'generic/platform=iOS Simulator' \
  -only-testing:PokiTests/KeyRotationTests
```

新增 13 个测试（轮巡 / leastUsed / AIMD 上限学习 / 持久化 / 分钟额度 /
Codable 旧数据兼容 / 端到端换 key / 全 key 挂掉 / 单 key 行为不变 / 后备模型）。

**本地无 Swift 工具链，这些测试尚未实际运行过**——这是唯一没被验证的一环。
若某个测试失败，把失败信息发我，我改。

## 3. 打 IPA（免费 Apple 账户，7 天签名）

按仓库自带文档：`docs/install.md` / `INSTALL-IPHONE.md` / `docs/iphone-guide.zh-CN.md`
等。要点：

```bash
# 归档
xcodebuild archive \
  -scheme Poki \
  -configuration Release \
  -archivePath build/Poki.xcarchive

# 导出（需要含 device 的 provisioning profile）
xcodebuild -exportArchive \
  -archivePath build/Poki.xcarchive \
  -exportOptionsPlist ExportOptions.plist \
  -exportPath build/ipa
```

免费账户签名要选「Automatically manage signing」+ 个人 Team，
并用 `docs/install.md` 里的方式装到 iPhone（USB 或 Poki Setup）。

## 4. 装好后怎么用（本次改动的目的）

设置 › 模型 › 自定义服务：
1. 地址填 Agnes（或任何 OpenAI 兼容网关，须以 `/v1` 结尾）
2. **第一个 key** 照旧填
3. 「Other API Keys」里「Add Another API Key」逐个加你的 Agnes 多 key，
   每个 key 旁边的 ⚡ 可单独测通
4. 「When This Service Is Busy」（即 RoutingSection）里：
   - 多 key 策略：`Least limited`（默认）/ `Round robin` / `Least used`
   - 每分钟限额、429 冷却时长、全部 key 冷却时的等待上限
   - 「If Every Key Is Resting」可选另一套服务作后备模型
5. 之后 429 不会再弹到脸上：被限流的 key 自动休息，
   同请求换下一个 key 重发，模型名不变；日志（Debug 页）能看到
   本次用了哪几个 key、被限流几次、等了多久（key 全部打码）。

## 已知边界

- 429 的冷却时长是本地配置值，不读服务方 `Retry-After`（抛错路径拿不到头，
  见 `CustomEndpointClient` 的注释）
- WDA 子模块是浅克隆，跑 iOS runner 够用；要完整历史见对话记录

## 上游同步状态

（由定时预检任务每 30 分钟自动刷新一次）