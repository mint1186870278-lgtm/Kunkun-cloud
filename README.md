# Kunkun Cloud · 困困云

**Your little bedtime companion.**

DDC 2026 地瓜机器人黑客松 · 2026.12.05—2026.12.07

## 01. Project Overview｜项目介绍

困困云面向到了睡觉时间还在刷手机、想规律作息却很难主动停下来的人。用户打算再看五分钟，下一次看时间时，原定的睡觉时间往往已经过去。困困云把用户设定的作息变成手机上的到点提醒和限制，并保留一次操作即可申请短暂放行的入口。

手机限制、入睡陪伴和睡眠记录常常是三个独立环节。困困云希望把它们接成一晚的体验，从睡前放下手机，到实体伙伴陪伴，再到清晨查看反馈。当前手机端可以独立运行，实体陪伴与设备测量仍需接入和实测。

## 02. Product Experience｜产品体验

**设置作息 → 主动催睡 → 系统级屏幕干预 → 五分钟临时放行 → 实体伙伴陪伴与非穿戴监测 → 次日晨报**

| 用户步骤 | 当前进度 |
| --- | --- |
| 设置睡觉与起床时间 | 双端已有本地存储和跨午夜作息计算。手机可以跳过设备连接。 |
| 到点催睡、起床解除 | Android 有闹钟和无障碍遮罩。iOS 有系统 Shield 和 Device Activity 扩展。最新版本的系统时序与设备兼容性仍待真机验证。 |
| 再等五分钟 | Android 已实现临时放行及到期复限，截止时间受起床边界约束。iOS 有技术验证入口和扩展恢复候选机制，正式产品路径与真机回调仍待验证。 |
| 实体陪伴、非穿戴监测 | 产品目标。Android 的接入接口已准备，iOS 有设备接口及注入点。实体行为与测量能力待硬件记录确认。 |
| 次日晨报 | 双端已有报告与无数据界面。Mock 使用标记过的样本。真实设备数据送达、有效性与稳定性尚待验证。 |

![困困云正式 Figma 设计稿，依次为作息、再等五分钟及晨报](assets/product-flow.png)

*正式黑白 Figma 设计稿。晨报数字为样例，画面用于说明产品体验。*

## 03. System Architecture｜系统架构

![困困云架构。实线为已实现的手机内链路，虚线为预留的真实设备、RDK X5、传感器及执行机构链路](assets/system-architecture.png)

| 环节 | 手机端实现 | 设备端待确认 |
| --- | --- | --- |
| **感知** | 读取本地作息、当前时间和系统权限。Android 无障碍服务根据窗口状态事件判断前台应用类别，无需读取窗口内容。iOS 使用 Device Activity 的系统活动边界。 | 实际接线、传感器采样项及人体或环境数据获取方式。 |
| **决策** | 按当地时间判断夜间窗口，处理跨午夜、临时放行截止和起床解除。iOS 系统复限候选依赖配置及回调。 | RDK 实际运行的程序、输入处理、行为触发逻辑，以及是否运行端侧模型。 |
| **执行** | Android 由 AlarmManager 触发作息检查并由 AccessibilityService 显示遮罩。iOS 由 ManagedSettings 应用 Shield，扩展处理活动边界及 Shield 操作。 | 实际执行机构、控制总线、动作触发方式及停机行为。 |
| **反馈** | App 接收设备状态或报告就绪事件，按来源验证报告。报告界面支持睡眠时长、时间轴及已提供的指标。没有有效数据时显示无数据。 | 真实测量项目、报告样本、单位、数据质量，以及设备到手机的传输结果。 |

### RDK X5 的职责

方案将 RDK X5 放在设备侧，预留承接传感器输入、设备侧处理、执行器控制及状态或报告回传。当前能确认的是团队设备资源记录，实际运行的板卡、程序、模型、接线及设备行为待补充。

| 已记录的资源 | 状态 |
| --- | --- |
| RDK X5 8GB × 1、RDK X5 4GB × 1 | 两块均已借出，实装板卡待确认 |
| Orbbec Gemini 336L × 1 | Gemini 335 的预留替代设备 |
| 飞特舵机 HD-1910-C001 × 4 | 2 个在借，2 个待领取 |
| 飞特舵机 ST-3215-C018 × 2 | 已批准，待领取 |
| mmWave 毫米波雷达 | 队友自带，型号和接入状态待确认 |

## 04. Technical Implementation｜技术实现

### Mobile Application

- **Android · IMPLEMENTED / BUILD_VERIFIED。** Kotlin 与 Jetpack Compose 提供产品页面，`PlanController` 协调本地计划、时间窗口及放行。AccessibilityService 和 AlarmManager 负责系统催睡和恢复。Release 02 将 Mock 设备、演示入口及模拟设置隔离到 Debug 或测试源集。目标设备仍需验证遮罩、复限、权限撤销和重启行为。
- **iOS · IMPLEMENTED / BUILD_VERIFIED（复限产品路径待验证）。** SwiftUI 连接 `KunkunCore` 和原生 Screen Time 服务。FamilyControls 完成个人授权，ManagedSettings 设置限制，DeviceActivity Monitor、Shield Configuration 和 Shield Action 三个扩展共享 App Group 状态。GitHub Actions 已验证当前 iOS 源码的无签名 SDK 构建、Mock 模拟器路径及 SwiftPM 测试，签名运行与系统回调待真机验收。

### Hardware Integration

- **Android · INTERFACE_READY。** `MainActivity.ProductScreen → ProductSession.connect → DeviceSelector → DeviceService`。服务实例来自 `KunkunApplication.createRealDevice()`，当前返回空值。接口包含发现、连接、断开、重连、状态与报告就绪事件、作息同步、催睡与放行事件、最新报告读取。测试 adapter 已走通注入与转发。正式模式允许设备不可用时继续设置作息。
- **iOS。** `ProductRoot → ProductFlow → ApplicationCoordinator → DeviceService`。协议支持连接、断开、重连、状态事件和读取最新报告，`ProductFlow` 接受可选的真实服务实例，应用入口当前未注入。独立发现、出站作息同步及催睡事件尚未进入 iOS 设备协议。报告按来源校验和缓存。

### Robotics & Sensing

待硬件队补充实际板卡与接线、RDK 镜像和程序入口、传感器型号及实际采样字段、算法和执行器控制方式、公开许可与可重复的测试证据。两端目前均无真实 Transport Adapter，协议、配对和消息格式尚待确认。

## 05. Hackathon Achievements｜现场成果

### Pre-existing Work｜赛前已有基础

赛前已形成产品概念、系统权限预研、双语 UI/UX 与手绘 IP 设计基础。12 月 3–4 日的检查点已有 KunkunCore、iOS Screen Time 工程、双语产品页、Mock 流程和时间滚轮，已有早期 iOS 模拟器记录。用户研究的规模、各视觉稿的首次完成日期，以及硬件与算法的赛前基线仍待核实。

### On-site Development｜现场新增

| 可追溯的赛事期间记录 | 可确认的增量 |
| --- | --- |
| 12 月 5 日 `d4bf335`、`9105df2` | Android 原生 MVP 与双端正式视觉对齐进入该日检查点。Android 的各项功能首次实现时点待核，不将整个 MVP 计作现场从零开发。 |
| 12 月 6 日 `683b9ab` | 修正双端英文主标题字重及字形，统一使用 Libre Baskerville Bold。 |
| 12 月 6 日 Release 02 验证记录 | Android 正式模式脱离 Mock。接入点、失败回退、事件转发和报告来源校验进入当前交接源码。新增 4 个回归场景并完成签名构建和验证。 |
| 硬件开发与软硬件联调 | 待对齐队友的赛前基线、现场代码和上板记录，再计入现场成果。 |

检查点和报告用于确认当时可见的增量，无法确定所有工作的首次实现时间。

## 06. Team Contributions｜成员贡献

- **Rachel / 马佩英，产品与软件。** 负责目标场景和产品规则、UI/UX 与手绘 IP 视觉方向，以及 iOS/Android 的架构、原生实现、硬件接口和交付。组织 AI Agent 实现、人工审查与修正，推动回归和签名构建核验。
- **硬件侧。** 正式姓名和个人交付待队友确认。待核实范围包括机器人设计与机械结构、嵌入式和 RDK 程序、传感器与睡眠监测、执行机构控制及设备通信。

## 07. AI Native Development｜AI 原生开发

**Human-Initiated, Agent-Executed**

产品负责人发起需求或缺陷修正，把产品规则、Figma、源码、平台约束和测试结果交给 Agent。Agent 产出技术方案、代码与接口、测试或构建报告。人工逐项审查、纠偏，再用回归验证和检查点记录改动。

| 案例 | 人工发现或决定 | Agent 工作和结果 |
| --- | --- | --- |
| 原生系统催睡 | 确认当地作息、跨午夜、权限撤销和安全退出要求。 | 落地 Screen Time 扩展与 Android 调度、遮罩，加入作息及恢复测试。系统回调仍待真机验收。 |
| 正式 UI 与字体修正 | 对照 Figma 发现英文主标题字形与字重偏差。 | 对齐双端原生 UI，恢复 Libre Baskerville Bold 并核对资源；当前版本的真机视觉仍待检查。 |
| Release 02 正式模式 | 人工试用反馈正式入口出现 Mock demo 和 Connect Mock device。 | 隔离源集，改接正式入口并重新签名；包内容与单测核验通过，更新版本待真机复验。 |
| 硬件接口审计 | 确认先准备接口，通信方案由双方核实。 | 识别真实通信缺口并落实 Android adapter 注入和测试，状态达到 INTERFACE_READY。 |
| 回归与交付 | 按验证范围核对结果与构建证据。 | 运行双变体 JVM 回归、Lint、签名及 Bundletool 校验，以发布报告记录。 |

AI 在这里用于开发过程。产品运行时的手机作息由本地规则和系统 API 执行。硬件端是否使用模型有待实装资料。 [AI Native 案例与证据](docs/AI-NATIVE.md)

## 08. Validation & Results｜测试结果

| 平台 / 测试条件 | 期望 | 实际结果 | 状态 |
| --- | --- | --- | --- |
| Android Release 02，Gradle JVM 回归 | 验证跨午夜、放行恢复、离线保存及设备接口 | Debug 40/40，Release 40/40 | PASS |
| Android Release 02，APK/AAB 与 Lint | 可构建且包内正式模式正确 | APK/AAB 构建、APK v2/v3、AAB 签名与 Bundletool 校验通过；0 errors，9 warnings；DEX 核验通过 | BUILD_VERIFIED / PASS |
| Android Release 02，实体手机 | UI、覆盖安装、遮罩、五分钟与起床解除 | 发布环境无在线设备，未取得该版本真机证据 | BLOCKED |
| iOS，macOS CI，提交 `683b9ab` | 构建主 App 和三个扩展，验证 Mock UI 与 SwiftPM | 无签名 iOS SDK 构建、双语 Mock 模拟器 UI 和 SwiftPM 检查均通过；签名 iPhone 运行未验证 | BUILD_VERIFIED / PASS；真机 BLOCKED |
| 硬件及端到端 | 真实连接、断线重连、作息送达、设备行为和真实报告 | Android 接口就绪；真实 transport 和整夜闭环未验证 | NOT_RUN |

[完整测试条件、JUnit 摘录及限制](docs/TEST-RESULTS.md) · [无签名 iOS 构建](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638252) · [双语 Mock 模拟器](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638227) · [SwiftPM](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638224)

### Known Limitations｜已知限制

- iOS 系统路径需要签名、FamilyControls、App Group 和真机授权。五分钟候选机制的自主复限、锁屏和撤权行为需要实测。
- Android 遮罩依赖无障碍服务和精确闹钟访问。各厂商系统的后台管控及重启恢复尚待目标设备验证。
- 当前晨报示例来自 Mock 或设计稿。真实来源、测量准确性及与手机联动的完整流程仍待验证。

## 09. Getting Started｜安装与复现

### Android · 0.1.1 (versionCode 2)

工程在 `android/`。需要 JDK 17、Android SDK Platform 35、Build Tools 35.0.0、Platform Tools。Gradle Wrapper 8.11.1，AGP 8.9.2，最低 Android 8.0（API 26）。设置本机 `JAVA_HOME` 和 `ANDROID_HOME`。首次构建需要拉取声明的 Gradle 依赖。Windows 建议解压到短的 ASCII 路径。

Gradle 脚本从源码根目录的 `artifacts/tmp/android-toolchain/debug.keystore` 读取 Debug 签名。先创建该目录，并复制自己由 Android 工具生成的标准 Debug keystore。若还没有，可先用 Android Studio 对任意新建项目执行一次 Debug 构建，生成文件通常位于用户目录的 `.android/debug.keystore`。

```sh
cd android
sh ./gradlew :app:assembleDebug :app:testDebugUnitTest :app:testReleaseUnitTest :app:lintRelease
sh ./gradlew :app:assembleDebugAndroidTest
# 连接测试手机或启动模拟器后
sh ./gradlew :app:connectedDebugAndroidTest
```

Windows PowerShell 在 `android/` 使用 `.\gradlew.bat` 运行同样的任务。Debug APK 位于 `android/app/build/outputs/apk/debug/app-debug.apk`，可用 `adb install -r app/build/outputs/apk/debug/app-debug.apk` 从 `android/` 安装。也可执行 `:app:assembleRelease` 构建未签名 Release，输出位于 `android/app/build/outputs/apk/release/`。Debug 与团队签名 Release 的签名不同，Android 可能拒绝覆盖安装。

首次使用可跳过设备连接并保存作息。需要真实屏幕干预时，在系统设置手动启用困困云催睡无障碍服务。Android 12 及以上按提示允许「闹钟和提醒」特殊访问。到点后打开普通第三方 App 检查遮罩，点「再等五分钟」，观察到期复限及起床解除。结束时在 App 内停止催睡，或在系统设置关闭对应无障碍服务。用 Debug 菜单中的 Mock demo 可走模拟流程，模拟时钟与正式计划隔离。

### iOS · 0.1.0 (build 1)

使用 macOS、Xcode 16.4 或兼容版本以及 iOS SDK。最低 iOS 16。打开根目录 `KunkunCloud.xcodeproj`，选择共享 `KunkunCloud` scheme。内嵌目标为 `KunkunActivityMonitor`、`KunkunShieldConfiguration`、`KunkunShieldAction`；UI 测试目标为 `KunkunCloudUITests`。Swift Package 使用 Swift 5.9 或以上，从同目录解析。

```sh
swift --version
swift package describe
swift build
swift test
xcodebuild -project KunkunCloud.xcodeproj -scheme KunkunCloud \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath .build/ios CODE_SIGNING_ALLOWED=NO build
xcrun simctl list devices available
# 替换为已安装的 iPhone 模拟器 UDID
xcodebuild test -project KunkunCloud.xcodeproj -scheme KunkunCloud \
  -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' -parallel-testing-enabled NO
```

模拟器可从右上角菜单进入 Mock demo，或使用启动参数 `-product-ui-mock`。真机用自己的 Apple 开发团队设置 `KUNKUN_BUNDLE_PREFIX` 和 `KUNKUN_APP_GROUP`，为主 App 和三个扩展配置 Family Controls、同一 App Group 及相应开发签名。启用 iPhone Developer Mode 并授权屏幕使用时间。测试结束后可在 App 停止系统催睡，或在 iOS 设置撤销屏幕使用时间访问。 [原生工程与真机验证步骤](docs/native-screen-time-handoff.md)

单独复现核心 Mock 时，可给 ApplicationCoordinator 和 MockScreenTimeService 注入同一可控时钟，以 FileLocalPersistence 使用独立测试目录。设置 23:00–07:00，在睡前、到点、五分钟截止及起床边界调用 reconcile。MockDeviceService 可模拟连接完成、掉线与无数据。现成用例位于 Tests/KunkunCoreTests。

### 硬件连接

当前可直接运行无硬件路径。Android 可在 `Intervention.kt` 的 `KunkunApplication.createRealDevice()` 注入实现 `DeviceService` 的 Real adapter。iOS 可在 `ProductScreens.swift` 的产品组合入口把 `.device` 来源服务传给 `ProductFlow(..., actualDevice:)`。板端运行环境、接线、固件启动命令和联调步骤有待实际资料确认。

字体使用 DM Sans、DynaPuff、Libre Baskerville、Noto Sans SC 和 Noto Serif SC。相关许可证随源码保留。 [iOS 字体许可证](Native/App/Fonts/) · [Android 字体许可证](android/app/src/main/assets/fonts/)

## 10. Future Work｜后续改进

1. 确认实际板卡、传感器、执行器和设备协议，实现并验证双端真实通信。
2. 在目标 Android 和 iPhone 上验证限制、五分钟自主复限、安全退出和重启恢复。
3. 使用设备生成的合法、缺失及异常报告样本，验证发送、接收、断线重连和晨报呈现。
4. 跑通并记录一晚完整流程，在此基础上调整实体陪伴的行为和时机。
