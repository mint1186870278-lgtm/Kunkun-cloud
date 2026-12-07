# Kunkun Cloud · 困困云

**Your little bedtime companion.**

DDC 2026 地瓜机器人黑客松 · 2026.12.05—2026.12.07

## 01. Project Overview｜项目介绍

Kunkun Cloud 困困云是一款软硬件结合的智能睡眠陪伴机器人，通过移动端主动催睡、实体机器人陪伴及睡眠晨报，探索从睡前到次日清晨的完整睡眠体验。

困困云面向到了睡觉时间还在刷手机、想规律作息却很难主动停下来的人。用户设定作息后，手机在睡前提供提醒和屏幕干预，枕形机器人承接床边陪伴，清晨通过晨报回顾一晚。双 RDK X5 架构将端侧视觉与机构控制分工，探索让陪伴从屏幕延伸到床边。

## 02. Product Experience｜产品体验

**设置作息 → 主动催睡与五分钟放行 → 枕边机器人陪伴 → 非穿戴式监测 → 次日晨报**

- **睡前。** 用户设定睡觉与起床时间，手机按当地作息提醒并介入屏幕使用。Android 支持五分钟临时放行、到期复限和起床解除。iOS 通过系统 Shield 提供催睡干预，并设有临时放行恢复机制的技术验证入口。
- **夜间。** 枕形机器人将陪伴带到床边。赛事实拍展示了原型在垫面起步、移动和转向。类心跳触觉反馈和非穿戴式监测属于夜间体验设计。
- **清晨。** 晨报将睡眠时长、时间轴和可用指标组织成一页反馈。双端均有报告视图和无数据视图。

![困困云正式 Figma 设计稿，依次为作息、再等五分钟及晨报](assets/product-flow.png)

*困困云移动端正式黑白设计稿。晨报数字为样例。*

## 03. System Architecture｜系统架构

双 RDK X5 方案将俯视视觉感知与枕侧运动控制分开。视觉端以 YOLO11n 和 Horizon BPU 在端侧处理俯视图像、识别枕体，枕侧负责驱动肌腱传动机构。移动端依据用户的作息管理睡前干预，并提供晨报入口。

| 环节 | 机器人侧设计 | 移动端 |
| --- | --- | --- |
| **感知** | 俯视相机采集场景图像，视觉侧 RDK X5 使用 YOLO11n 在 Horizon BPU 上做枕体检测。 | 使用当地时间、用户作息及系统事件确定催睡窗口。 |
| **决策** | 感知与运动控制分别由视觉侧和枕侧 RDK X5 承担，分开处理图像推理与机构动作。 | 计算跨午夜作息、临时放行截止及起床边界。 |
| **执行** | 枕侧通过肌腱驱动腿部机构，并以类心跳触觉作为陪伴反馈设计。 | Android 使用无障碍遮罩，iOS 使用 Screen Time Shield。 |
| **反馈** | 设计包括触觉反馈与动作安全机制。 | 晨报界面呈现睡眠时长、时间轴及可用指标，并按来源校验报告。 |

## 04. Technical Implementation｜技术实现

### Robotics & Sensing｜机器人与感知

- **端侧视觉。** 俯视相机提供环境视角，YOLO11n 的检测对象是枕体。双 RDK X5 的分工把图像推理放在视觉侧，把运动控制放在枕侧。
- **肌腱驱动机构。** 枕形外观贴合睡前场景，腿部机构采用肌腱传动设计。已有实体原型，正式演示中可见它在同一垫面启动、推进和转向。
- **陪伴交互。** 运动与类心跳触觉是实体陪伴的两类输出设计。

### Mobile Application｜移动端

- **Android。** Kotlin 与 Jetpack Compose 提供产品页面，PlanController 管理本地作息和五分钟放行。AccessibilityService 与 AlarmManager 负责系统催睡和恢复。Release 02 将 Mock 设备、演示入口及模拟设置隔离到 Debug 或测试源集。
- **iOS。** SwiftUI、KunkunCore 与原生 Screen Time 服务协作。FamilyControls 处理个人授权，ManagedSettings 设置限制。Device Activity Monitor、Shield Configuration 和 Shield Action 扩展通过 App Group 共享状态。

### DeviceService｜软硬件接口

Android 的 ProductSession → DeviceSelector → DeviceService 定义发现、连接、重连、作息与事件转发、报告读取接口。iOS 由 ProductFlow → ApplicationCoordinator → DeviceService 管理设备状态及报告读取。两端均保留适配器注入点，报告按来源校验。

## 05. Hackathon Achievements｜现场成果

### Pre-existing Work｜赛前已有基础

赛前已形成产品概念、系统权限预研、双语 UI/UX 与手绘 IP 设计基础。12 月 3–4 日的检查点包含 KunkunCore、iOS Screen Time 工程、双语产品页、Mock 流程和时间滚轮，并留有早期 iOS 模拟器记录。

### On-site Development｜现场新增

| 可追溯的赛事期间记录 | 可确认的增量 |
| --- | --- |
| 12 月 5 日 `d4bf335`、`9105df2` | Android 原生 MVP 检查点与双端正式视觉对齐。 |
| 12 月 6 日 `683b9ab` | 修正双端英文主标题字重及字形，统一使用 Libre Baskerville Bold。 |
| 12 月 6 日 Release 02 | Android 正式模式隔离 Mock，加入设备接入点、失败回退、事件转发及报告校验。新增 4 个回归场景并完成签名构建。 |
| 12 月 7 日硬件实拍 | 枕形机器人原型完成移动与转向展示，正式演示视频保留了连续动作。 |

## 06. Team Contributions｜成员贡献

- **Rachel / 马佩英，产品与软件。** 负责目标场景和产品规则、UI/UX 与手绘 IP 视觉方向，以及 iOS/Android 的架构、原生实现、硬件接口和交付。组织 AI Agent 实现、人工审查与修正，推动回归和签名构建核验。
- **硬件侧。** 枕形机器人原型、机械机构、端侧感知和运动控制是硬件开发的主要工作。

## 07. AI Native Development｜AI 原生开发

**Human-Initiated, Agent-Executed**

产品负责人发起需求或缺陷修正，把产品规则、Figma、源码、平台约束和测试结果交给 Agent。Agent 产出技术方案、代码与接口、测试或构建报告。人工逐项审查、纠偏，再用回归验证和检查点记录改动。

| 案例 | 人工发现或决定 | Agent 工作和结果 |
| --- | --- | --- |
| 原生系统催睡 | 确认当地作息、跨午夜、权限撤销和安全退出要求。 | 落地 Screen Time 扩展与 Android 调度、遮罩，加入作息及恢复测试。 |
| 正式 UI 与字体修正 | 对照 Figma 发现英文主标题字形与字重偏差。 | 对齐双端原生 UI，恢复 Libre Baskerville Bold 并核对资源。 |
| Release 02 正式模式 | 人工试用反馈正式入口出现 Mock demo 和 Connect Mock device。 | 隔离源集，改接正式入口并重新签名；包内容与单测核验通过。 |
| 软硬件接口 | 定义设备状态、作息事件和报告的交互边界。 | 实现 Android 适配器注入与回归测试，达到 INTERFACE_READY。 |
| 回归与交付 | 按验证范围核对结果与构建证据。 | 运行双变体 JVM 回归、Lint、签名及 Bundletool 校验，以发布报告记录。 |

本节记录开发过程中的 AI 协作。机器人侧 YOLO11n 端侧视觉方案见技术实现章节。 [AI Native 案例与证据](docs/AI-NATIVE.md)

## 08. Validation & Results｜测试结果

| 平台 / 测试条件 | 期望 | 实际结果 | 状态 |
| --- | --- | --- | --- |
| Android Release 02，Gradle JVM 回归 | 验证跨午夜、放行恢复、离线保存及设备接口 | Debug 40/40，Release 40/40 | PASS |
| Android Release 02，APK/AAB 与 Lint | 可构建且包内正式模式正确 | APK/AAB 构建、APK v2/v3、AAB 签名与 Bundletool 校验通过；0 errors，9 warnings；DEX 核验通过 | BUILD_VERIFIED / PASS |
| iOS，macOS CI，提交 `683b9ab` | 构建主 App 和三个扩展，验证 Mock UI 与 SwiftPM | 无签名 iOS SDK 构建、双语 Mock 模拟器 UI 和 SwiftPM 检查均通过 | BUILD_VERIFIED / PASS |
| 枕形机器人原型，赛事实拍 | 展示实体机构的运动效果 | 实拍记录了起步、移动和转向 | 原型演示 |

[完整测试条件、JUnit 摘录及限制](docs/TEST-RESULTS.md) · [无签名 iOS 构建](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638252) · [双语 Mock 模拟器](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638227) · [SwiftPM](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638224)

### Known Limitations｜已知限制

- **设备通信。** Android 接口为 INTERFACE_READY，已有测试适配器调用证据。两端尚无接入真实硬件的传输适配器，通信协议、配对、重连和报告回传仍待联调。iOS 当前协议覆盖设备状态与报告读取，独立发现和出站作息事件尚未接入。
- **机器人与测量。** 实拍证实原型移动和转向。双 RDK X5 分工、YOLO11n/BPU 部署、肌腱机构控制及触觉反馈按技术方案描述，仍需与实装记录核对。自主导航、非穿戴测量准确性及整夜闭环尚未验证。晨报示例使用 Mock 或设计样例。
- **手机真机。** Android Release 02 的覆盖安装、遮罩与系统恢复仍待目标机验证。iOS 已有无签名构建和模拟器结果，签名真机上的 Shield、五分钟复限、锁屏及撤权回调仍待验证。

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

Android 适配器的入口是 `Intervention.kt` 中的 `KunkunApplication.createRealDevice()`。iOS 在 `ProductScreens.swift` 的产品组合入口通过 `ProductFlow(..., actualDevice:)` 注入 `.device` 来源服务。

字体使用 DM Sans、DynaPuff、Libre Baskerville、Noto Sans SC 和 Noto Serif SC。相关许可证随源码保留。 [iOS 字体许可证](Native/App/Fonts/) · [Android 字体许可证](android/app/src/main/assets/fonts/)

## 10. Future Work｜后续改进

下一阶段以完整过夜演示为目标，从手机催睡、枕边机器人陪伴到清晨回传一份真实报告。用目标设备上的行为和报告反馈迭代陪伴动作、触觉节奏及晨报呈现。
