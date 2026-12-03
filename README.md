# 困困云 · Kunkun Cloud

CP01-A 提供供 iOS App 和后续扩展复用的 `KunkunCore` 本地 Swift Package。Swift 5.9 及以上，依赖 Swift 标准库与 Foundation。包的平台下限为 iOS 16、macOS 12，实际 iOS App 部署目标由 CP01-B 确认。

## 目录

- `Sources/KunkunCore` 包含作息计算、状态协调、存储、晨报，以及可替换的 Screen Time 和设备接口与 Mock。
- `Tests/KunkunCoreTests` 包含 XCTest 单元测试和首次使用、到点限制、临时放行、设备恢复和报告的集成测试。
- `docs/phase-0` 保存审查与验收基线。

## SwiftUI 接入

在 Xcode 添加本地包及 `KunkunCore` 产品。在 Main Actor 创建一个 `ApplicationCoordinator`，注入 `ScreenTimeService`、`DeviceService`、`LocalPersistence` 及按需获取当前时间、本地日历和时区的 `ScheduleContext` 闭包。把 App 私有存储目录传给 `FileLocalPersistence`。

| 入口 | 页面用法 |
| --- | --- |
| `restore()`、`state`、`observeStates()` | 首次加载作息、授权、限制状态。单个视图模型收集状态流，初次订阅得到当前状态。 |
| `requestAuthorization()`、`revokeAuthorization()`、`saveSchedule(_:activeUnlock:)` | 读取 `setup` 与 `controlFailure` 展示引导和错误，修改作息期间若有有效放行，传入明确的产品决策。 |
| `reconcile(_:)`、`requestTemporaryUnlock(id:scope:repeatRule:)` | 回前台或时钟变化时重算。读取 `schedule` 的时间窗口与边界，读取 `restriction` 的逻辑限制和截止。每次用户请求分配 UUID，重试同一请求复用该 ID。重复放行和续期必须明确传入规则。 |
| `connect(to:)`、`disconnect()`、`reconnect()` | 绑定 `state.device`。视图模型生命周期内运行单个 `runDeviceEvents()` 任务，退出时取消。设备适配器的代次及修订号用于过滤旧事件。 |
| `refreshLatestReport()`、`loadCachedReport()` | 分别读取设备当前报告和同来源缓存。区分未读取、无数据、有数据和错误。报告 ID 在来源内用于去重，显式标出 Mock。 |

## 可重复的 Mock 演练

1. 给协调器和 `MockScreenTimeService` 注入同一可控时钟，从上海时间 22:59 开始。授权并设置 23:00–07:00，推进到 23:00 并调用 `reconcile()`，读取夜间状态。
2. 传入指定的 Mock 解锁范围，推进到正好五分钟并刷新，可观察复限。推进到次日 07:00，观察起床解除。Mock 查询按传入时钟推导，界面刷新由演示驱动。
3. 注入 `MockDeviceService`，连接后调用 `finishConnection(generation:failure:)`。用 `simulateLinkLoss(generation:)` 模拟意外断线后重连。传入 `.timeout` 可复现失败。
4. 用 `phaseZeroReport()` 或 `.noData` 调用 `setReport(_:)`，验证同一展示入口。无效指标可经 `.available` 传入校验器，设备解码失败用 `.failure(.invalidData)` 表达。

## Mac 验证

原生 App 和 Screen Time 扩展的无签名构建、开发签名与真机 Spike 步骤见 [CP01-B Mac / iPhone 交接](docs/native-screen-time-handoff.md)。

CP02 默认打开产品页面。右上角菜单可进入模拟演示、切换语言或打开独立开发验证入口。Simulator 工作流使用 Mock 跑双语用户路径并保留 XCTest 截图。产品插画来自项目 Figma 正式画板，公开分发已获项目负责人批准。DM Sans、Libre Baskerville、Noto Sans SC 和 Noto Serif SC 的字体子集与各自 OFL 文件位于 `Native/App/Fonts`。

在已配置的 Swift 5.9 或更新环境中，从仓库根目录执行

```sh
swift --version
swift package describe
swift build
swift test
```

当前 Windows 未发现 Swift 工具链。本地 Mac 可运行上述命令，标准 macOS Runner 的构建与测试结果见 [Swift CI](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/workflows/swift-ci.yml)。iPhone 系统回调和硬件通信仍需对应阶段验证。

五分钟作用域、重复延迟、Good night、App 内 Snooze、报告再次查看入口、改期与重连流程、系统回调容差仍待产品确认。极短窗口、DST 缺失/重复边界和放行中的时钟跳变有明确待决策输出。JSON 存储在单进程内原子写入，跨进程和系统副作用恢复由 CP01-B 接入。
