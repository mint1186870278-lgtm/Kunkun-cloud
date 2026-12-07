# AI Native 开发记录

产品负责人使用需求、Figma 正式设计、平台约束和缺陷反馈启动任务。Agent 提交方案、代码、测试和验证结果。人工通过设计对照、试用反馈、范围确认与检查点复核决定下一轮修改。以下证据索引使用公开源码中的文件、提交短 SHA 和脱敏的测试摘录。

| 案例 | 输入及 Agent 实施 | 人工检查及修正 | 结果、证据与待验证项 |
| --- | --- | --- | --- |
| 原生系统催睡 | 输入是本地跨午夜作息、临时放行、到期恢复和撤权。Agent 拆分时间计算与系统副作用，完成 iOS Screen Time 工程和 Android 调度、遮罩。 | 产品侧明确系统授权、保护退出和设备解耦。iOS 将复限候选留在验证入口，以真机回调作为验收条件。 | iOS 赛前检查点 f0b0e6f、17d029a；Android 检查点 d4bf335。Android 回归通过，两端自主系统回调仍待当前版本真机验证。 |
| Figma → 双端 UI → 字体修正 | Agent 用正式中英文产品画板及黑白插画实现 SwiftUI、Compose 及遮罩。 | 人工对照发现英文主标题字形与字重偏差，要求恢复 Libre Baskerville Bold。 | 9105df2 为对齐检查点，683b9ab 为字体修正。已有字体资源与 APK 核对，当前真机视觉待复核。 |
| 正式模式修正 | 输入是人工试用发现正式入口出现 Mock demo 和 Connect Mock device。Agent 分离 Debug、Release 与测试源集，接通正式连接失败和跳过逻辑。 | 确认正式模式保留真实作息和语言，设备未接入时不显示假报告。 | Release 02 的正式包内容核验、构建与签名通过。初始试用反馈和新版静态验证各有独立范围；没有当前版本真机截图。 |
| 架构差距与 adapter 注入 | 架构审计识别设备协议和真实 transport 缺口。Agent 落地接口、空工厂、注入测试、报告来源校验和断开处理。 | 确认暂不预设地址、协议或固件实现，先保证离线作息可用。 | Android INTERFACE_READY，iOS 有设备协议与产品注入点。真实设备通讯和端到端验证未执行。 |
| 自动化回归和交付 | Agent 运行 Debug/Release JVM、Lint、构建、签名和包内容校验，留下可追踪的测试结果。 | 核对回归范围、模拟与正式隔离、版本号、验签和验证环境。 | Release 02 两个变体各 40/40，构建和签名通过。覆盖安装、真机催睡以及完整设备链路仍待实测。 |

[产品基线](phase-0/01-product-baseline.md) · [iOS 验证方案](native-screen-time-handoff.md) · [双端 UI 设计证据](../assets/product-flow.png) · [验证矩阵及 JUnit 摘录](TEST-RESULTS.md)

源码入口可在 `Native/App/ProductScreens.swift`、`Native/Shared/NativeScreenTime.swift`、`android/app/src/main/java/com/kunkuncloud/android/Intervention.kt`、`ProductModel.kt`、`Device.kt` 和 `android/app/build.gradle.kts` 查到。Release 02 的正式模式及接口变更来自当前工作树快照。AI 协作发生在开发期，板端是否有运行时 AI 尚待实装证据。
