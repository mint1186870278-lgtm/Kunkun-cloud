# 测试结果与证据

## Android 0.1.1 (versionCode 2)

Release 02 取自 `feat/ui-alignment` 的 `683b9ab` 及当时 Android 工作树。以下复用该次发布验证，README 更新未重新执行产品构建或设备测试。

| 功能 | 环境及条件 | 期望 | 实际 | 状态与限制 |
| --- | --- | --- | --- | --- |
| 时间窗口和调度 | Gradle JVM；跨午夜、时区、放行截止、进程重建 | 作息与放行截止可重复计算 | SleepCoreTest 15/15 | PASS；尚未覆盖目标机的系统回调 |
| 应用和设备接口回归 | Gradle JVM；离线、假 adapter、报告来源及模式切换 | 正式连接可失败并继续保存，来源隔离 | CheckpointRegressionTest 25/25；Debug 与 Release 各 40/40（含 SleepCoreTest） | PASS；adapter 用测试对象 |
| Release 静态和产物 | Lint、APK/AAB 构建、DEX 检查 | 可构建，正式入口存在，Mock 实现及标签缺席 | Lint 0 errors、9 warnings，Release 构建与包内容核验通过 | BUILD_VERIFIED / PASS |
| 签名和包格式 | APK/AAB 验签、Bundletool 1.17.2 | 包通过验签与格式校验 | APK v2/v3、AAB 验签与 Bundletool 校验通过 | PASS；实机覆盖安装仍待验 |
| UI、系统遮罩与五分钟 | 目标 Android，系统权限、闹钟、锁屏/重启 | 能到点提醒、放行、复限并安全退出 | Release 02 环境无在线设备或可用模拟器 | BLOCKED |

[Release 02 JUnit SleepCoreTest](evidence/release-02-sleep-core.xml) · [Release 02 JUnit CheckpointRegressionTest](evidence/release-02-regression.xml)

这两份 JUnit 文件保留用例名、计数和结果，移除了开发机主机名。两份 XML 的组合是发布归档中的 40 项结果；两个变体均通过的结论来自同一发布验证记录。

## iOS 0.1.0 (build 1)

| 功能 | 条件 | 期望与实际 | 状态与限制 |
| --- | --- | --- | --- |
| Xcode 配置、扩展和资源 | Windows 只读静态检查 | 本地 Swift 包、共享 scheme、扩展嵌入、Info.plist、App Groups/FamilyControls 及黑白资源检查通过 | PASS（静态） |
| iOS 无签名 SDK 构建 | GitHub Actions，macOS，提交 683b9ab | 编译 App 和三扩展并核对嵌入产物，运行成功 | BUILD_VERIFIED / PASS |
| 双语 Mock 产品 UI | 同一提交，GitHub Actions iPhone 模拟器 | 双语 Mock 用户路径与时间滚轮测试运行成功 | PASS，模拟器范围 |
| SwiftPM | 同一提交，GitHub Actions macOS | Swift 包构建和测试运行成功 | PASS |
| 签名 iPhone 系统路径 | 开发签名、已注册 iPhone、系统授权 | 需验证 Shield、放行复限、起床与撤权 | BLOCKED（本次无签名真机证据） |

[无签名 iOS 构建](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638252) · [双语 Mock 模拟器](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638227) · [SwiftPM](https://github.com/mint1186870278-lgtm/Kunkun-cloud/actions/runs/47626638224) · [真机验证步骤](native-screen-time-handoff.md)

## 硬件和完整闭环

| 功能 | 验收条件 | 实际 | 状态 |
| --- | --- | --- | --- |
| Android adapter 调用链 | 测试 adapter 接受发现、连接、作息和事件调用，拒绝 Mock 报告来源 | JVM 注入测试覆盖，真设备 adapter 尚未实现 | INTERFACE_READY |
| RDK、传感器和执行机构 | 有可识别的固件版本、接线、启动与重复运行记录 | 暂无可核实的设备端运行材料 | NOT_RUN（现有可核实证据） |
| 完整过夜闭环 | 催睡 → 实体动作 → 实测数据 → 晨报，包含断线重连 | 暂无真实数据、协议或联调记录 | E2E NOT_RUN |

`BUILD_VERIFIED` 描述构建证据，`DEVICE_VERIFIED` 要求目标手机或硬件实测，`E2E_VERIFIED` 要求完整真实链路。当前记录尚不足以赋予后两项。
