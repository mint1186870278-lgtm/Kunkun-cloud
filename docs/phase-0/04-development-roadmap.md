# 困困云 · Phase 0 开发路线

当前结论 **CONDITIONAL GO**。产品负责人批准 Phase 1 后，可独立推进纯逻辑及 Mock，同时优先验证 Screen Time。完整现场 MVP 取决于开发签名、真机核心链路和硬件数据。

## 环境核查及交接边界

当前工作目录在审查开始时为空，未有 Xcode 工程、Swift 源码、AGENTS.md 或 Git 仓库。Windows 构建号 18362，PowerShell 5.1，已发现 Git 2.52.0、Python 3.14.0、ripgrep 15.2.0、winget、Node、npm 和 gh。PATH 未发现 Swift、xcodebuild、XcodeGen 或 Tuist。未安装工具或初始化仓库。

| 环境 | 可交付和验证 |
| --- | --- |
| 当前 Windows | 写 Swift 源码、数据样例、跨午夜与边界用例、状态和恢复规则。可立即用脚本校验 JSON/文件，或独立核对用例的预期值。安装 Swift 前先核对当前 Windows build 和官方工具链要求，若不满足走 Mac 验证同一套 SwiftPM 用例。 [Swift Windows 安装](https://www.swift.org/install/windows/) |
| Windows 写、Mac 编译 | SwiftUI、FamilyControls、ManagedSettings/UI、DeviceActivity、UserNotifications、App Group 和扩展代码。Windows 上可审查文件和接口。 |
| Mac | 原生模板工程、能力、签名与嵌入、共享 scheme、SwiftPM 测试与 iOS 编译，开发安装。模拟器可用时核对 UI 和 Mock。 |
| iPhone | 实际授权、撤销、系统 Shield、所有可限制 App、紧急退出、回调延迟、强退、重启和跨午夜。真实外设协议确认后在目标手机联调。 |

## 实施次序

| 顺序 | 工作项 | 依赖与退出条件 |
| --- | --- | --- |
| 1 · P0 并行 | Windows 软件负责人准备纯 Swift 包和作息、放行、报告测试样例，同时建立 Mock 设备映射和数据校验。Mac 队友确认设备条件、团队账号权限、可用时段，搭建四 targets 并跑最小真机探针。 | 产品批准 Phase 1。Windows 任务无硬件依赖。Mac 出示签名、安装、真实个人授权和扩展回调证据。 |
| 2 · P0 | 先测 .all、Shield 按钮和撤销，再测五分钟两候选、睡前/起床、跨午夜及强退/锁屏。Mac 真机侧采集时间和版本。Windows 同步完善作息逻辑及 App Group 快照契约。 | 依赖签名安装。A02–A08、A13–A16 填实测。出现早于截止恢复、需要开主 App 或无法安全退出，优先修复并告知产品。 |
| 3 · P0 | 接通 SwiftUI 的授权→作息→限制链路、提醒及撤销入口。按已确认行为提交改期，接入连接/重连、纵向晨报和无数据 Mock。 | 基本系统探针验证后集成。产品确认关键按钮和流转，UI 复用设计现有组件参考。A01、A09–A12 通过目标环境。 |
| 4 · P0 对真硬件 / P1 对软件功能进度 | 队友给协议和示例后实现真实 adapter，跑陪伴触发（若被确认）、重连与实际有效晨报。 | 不阻塞 Windows 核心及 Mock，真实闭环必须通过 A10/A11 的硬件路径。 |
| 5 · P0 | 在 12 月 5–7 日比赛窗口内完成签名构建、固定现场设备和演示顺序，复验完整流程并保留证据。 | 优先使用开发签名 iPhone。五分钟和跨午夜需真实时钟至少各验证一次，Mock/快进仅补充逻辑验证。若核心未通过，明确展示范围，由产品负责人批准现场口径。 |

建议在 12 月 3–4 日锁定 Mac/真机时段和完成 P0 API 探针，赛期优先集成与联调。TestFlight、历史及视觉细化可视时间后置。Mac 交接项包括 macOS/Xcode/Swift 和 iOS 版本、Team/签名可用性、设备与 Developer Mode、可用时段、共享 scheme、构建命令和真机日志。账户持有人、可用 Mac/iPhone 和签名条件均待确认。
