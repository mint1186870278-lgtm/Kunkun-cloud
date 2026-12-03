# 困困云 · Phase 0 技术架构

## 架构决策

推荐 SwiftUI 主 App 与三个原生 Extension。个人授权的 API 起点为 iOS 16，项目部署版本由 Mac SDK、演示机和实测能力共同确定。将纯 Swift/Foundation 的作息计算、状态归约、报告校验和接口放入本地 Swift Package。Windows 与 Mac 共用测试用例，系统测试在 iPhone 上完成。[Apple Screen Time WWDC22](https://developer.apple.com/videos/play/wwdc2022/110336/)

| 层 | 责任 |
| --- | --- |
| Presentation | 双语 SwiftUI、欢迎/作息/设备/提醒/晨报。将视觉资源和样式留在展示层。 |
| Application State | 串接作息、授权、限制、通知、连接和报告。连接掉线独立于作息计划，报告来源随状态透传。 |
| Sleep Schedule Logic | 输入时钟、时区及作息，计算当前窗口、下一边界和临时放行有效期。不依赖 Apple 专属框架。 |
| Screen Time Service | 封装授权、监控计划及困困云自己的 named store。主 App/Monitor/Shield Action 共用薄协调逻辑，Apple token 留在适配层。 |
| Device Communication / Mock | 设备状态流、连接及报告读取。注入真实或 Mock 实现。 |
| Sleep Report Data Model / Local Persistence | 本地存储作息、限制控制快照和最近报告。仅 App/Extension 都需要的控制数据放进 App Group，晨报留在 App 私有存储。 |
| iOS Extensions | Device Activity Monitor 执行限制状态协调，Shield Configuration 返回外观，Shield Action 处理系统按钮。无需 Device Activity Report target，晨报数据来自硬件接口。 |

## Apple 公共 API 能力与实现计划

| 主题 | 官方确认与拟验策略 |
| --- | --- |
| FamilyControls、AuthorizationCenter | 首次进入授权步骤时调用 `AuthorizationCenter.shared.requestAuthorization(for: .individual)`，由系统展示授权与身份验证。记录批准、拒绝和错误，观察 `authorizationStatus` 并在恢复时复查。个人授权下可通过系统设置撤销，用户保留删除 App 的能力。App 内提供撤销入口，调用 `revokeAuthorization` 并以实际状态和错误确认结果。 [AuthorizationCenter](https://developer.apple.com/documentation/familycontrols/authorizationcenter) · [个人授权及设置入口](https://developer.apple.com/videos/play/wwdc2022/110336/) |
| ManagedSettings 全局策略 | 对专用 named store 的 `shield.applicationCategories` 设置 `.all(except: [])`，无需 Picker 或预枚举 token。独立网站策略未列入 MVP，浏览器作为 App 纳入实测。到期清理困困云自己的 store，其他限制来源继续由系统管理。文档把策略描述为覆盖全部类别，审查范围内未发现完整的系统 App 例外清单，逐台记录 Phone、紧急呼叫入口、Settings、困困云自身、Safari、普通系统 App、第三方 App 和新安装 App 的表现。系统紧急退出和撤销路径为上线门槛，无需现场拨打急救电话。 [分类策略](https://developer.apple.com/documentation/managedsettings/shieldsettings/activitycategorypolicy) · [应用类别](https://developer.apple.com/documentation/managedsettings/shieldsettings/applicationcategories) · [共享 named store](https://developer.apple.com/videos/play/wwdc2022/110336/) |
| ManagedSettingsUI / Shield | Configuration Extension 的 `ShieldConfigurationDataSource` 返回系统可配置的图标、颜色、标题、副标题和按钮等。Action Extension 的 `ShieldActionDelegate` 接收动作与不透明 token，按结果回调系统。候选为退出使用 `.close`，接受放行后尝试 `.none`，验证已打开 App 何时移除 Shield。`.defer` 用于延期响应/重绘，本身不负责解锁或计时。 [Managed Settings UI](https://developer.apple.com/documentation/managedsettingsui) · [ShieldActionDelegate](https://developer.apple.com/documentation/managedsettings/shieldactiondelegate) · [ShieldActionResponse](https://developer.apple.com/documentation/managedsettings/shieldactionresponse) |
| Bedtime / Wake | 每日重复 `DeviceActivitySchedule`，候选用本地时分注册一段跨午夜夜窗，检查 `nextInterval` 确实跨日并满足 15 分钟。Monitor 在 `intervalDidStart`、`intervalDidEnd` 按当前快照重算限制。活动结束、停监控都会触发回调，统一协调函数防止旧回调反向覆盖。如果跨日注册异常，先验证两个合法的边界触发窗口配合同一计算逻辑，避免拆出不足 15 分钟的片段。睡前提醒单独使用本地通知并处理通知权限。 [nextInterval](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/nextinterval) · [startMonitoring](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter/startmonitoring(_:during:events:)) · [intervalDidEnd](https://developer.apple.com/documentation/deviceactivity/deviceactivitymonitor/intervaldidend(for:)) · [本地通知](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app) |
| App Groups / Entitlements | 四个 target 的 App ID 配好 Family Controls 和同一 App Group，Extension 用 Xcode 原生模板和各自的 provisioning profile，App Group 用于业务快照，named store 用于系统限制。验签时检查主 App 与所有嵌入的扩展都带正确的 `com.apple.developer.family-controls` 与 `com.apple.security.application-groups`。 [Family Controls 配置](https://developer.apple.com/documentation/xcode/configuring-family-controls) · [App Groups 配置](https://developer.apple.com/documentation/xcode/configuring-app-groups) |

## 五分钟自动恢复 · P0 真机验证

Apple 将 Device Activity 监控区间下限设为 15 分钟。区间边界是回调最早时点，系统按设备使用触发，结束回调在区间外首次使用或活动期间停止监控时触发。当前找不到公开 API 对后台在墙钟第 300 秒执行给出保证。锁屏闲置和持续使用都要测，尤其是恢复时用户正在用获准 App 的场景。[15 分钟下限](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter/monitoringerror/intervaltooshort) · [回调语义](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/nextinterval)

1. **首测候选。** Shield Action 以按钮成功时间为起点计算截止（起床更早时按起床提前结束），写入待提交的授权记录，使用独立的一次性监控，起点设为截止时刻、终点留至少 15 分钟，保留主夜间计划。用绝对日期组件并验证解析后的 `nextInterval`，包括跨日和系统对秒的实际粒度。确认注册成功后提交授权并更新 store。注册或持久化失败时保持当前 Shield，记录错误，清理本次候选监控。到期优先由 Monitor 的 start 回调重算，end 回调和 App 激活补偿。
2. **第二候选。** 合法长窗口内用 `warningTime` 对齐 `intervalWillEndWarning` 与截止时间，例如在请求时开始、20 分钟结束、提前 15 分钟告警。以实际调度的绝对日期为准，并校验回调。Apple 说明了告警偏移，未证明本组合在持续使用、锁屏、强退或重启下的准点性。活动累计阈值只能验证使用量语义，墙钟五分钟依然用独立截止时间。前台计时器只更新显示，普通后台线程、通知以及 BGTask 的 earliestBeginDate 无法承担准点恢复。 [warningTime](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/warningtime) · [活动阈值](https://developer.apple.com/documentation/deviceactivity/deviceactivityevent/threshold) · [BGTask 时间语义](https://developer.apple.com/documentation/backgroundtasks/bgtaskrequest/earliestbegindate)
3. **范围待决策。** 单 App 可将 Action 的 token 放进临时 except 集合，整组放行可暂清困困云 store 的屏蔽项。两种都需真机检查当前界面、其他 App、到期恢复及授权撤销。重复点击做幂等处理，活跃期内是否可续期由产品确认，避免无界增加活动数量。若两个候选都达不到产品批准的口径，核心 MVP 保持阻塞，记录实测并交产品负责人裁定。

## 跨进程、恢复与状态一致性

- 作息用当地时分，业务区间取半开 `[bedtime, wake)`。跨日按日历求日期实例，避免用固定 24 小时加减。日历语义建议随当前时区，夏令时跳过/重复时刻及相同时间明确校验。短于 15 分钟的单夜窗会被拒绝，输入校验或独立边界方案由产品决策和实测决定。
- 控制快照包含计划版本、活动期标识、授权记录与截止时间。App/Action/Monitor 跨进程需要序列化读改写，建议 App Group 文件锁加原子替换，或一个事务型本地存储。对外调用按版本检查、在锁外执行并重新核对，防止回调重入。计划切换用待提交版本和上一份有效计划处理部分失败，完成前保留可恢复状态。使用活动名/版本拒绝过期回调，重复回调按当前状态幂等地应用。具体 App Group 并发及强杀恢复需实测。
- 决策顺序为授权可用、有效夜窗、当前快照中尚未到期的放行。过了起床边界即清除困困云限制。撤销时作废临时放行并尽力停掉自己的活动、清理自己的 store，保留作息。若困困云自身被屏蔽，验证从系统设置撤销仍然可达。
- App 启动/回前台、收到系统显著时间变更、Monitor 回调时重新校验当前本地时间、授权、注册活动和版本。进入不一致状态时重建自己缺失的计划，清理过期放行和残留限制。时钟回拨可延长绝对截止的表观剩余时间，拟对检测到的时间跳变使放行失效并重算，需产品确认。强退、重启（含首次解锁前后）、时区/DST 与外部撤权后的系统行为均未实测，尤其要在不打开主 App 的情况下观察回调和 store 实际状态。

## 工程、签名和发布

采用 **Mac 用 Xcode 原生模板直接维护一个 .xcodeproj**。四个 targets 由 Mac 队友维护，一个共享 scheme，纯逻辑用本地 Swift Package。交接记录 Xcode/Swift/iOS 版本、部署目标、Team/Bundle ID/App Group、嵌入关系、签名方式和构建/安装命令。干净检出跑一次 xcodebuild list、build，再签名并安装。XcodeGen 的 YAML 便于 Windows 编辑，但需要安装并固定生成器、验证扩展模板等价配置。Tuist 能用 Swift 描述工程，本项目四个 targets 暂无引入其工具链的收益。 [XcodeGen](https://github.com/yonaskolb/XcodeGen) · [Tuist 项目文档](https://tuist.dev/en/docs/guides/features/projects)

| 路径 | 所需权限 |
| --- | --- |
| 开发签名 / 自有 iPhone 安装 | Apple Developer Program 团队的开发能力，主 App 及三扩展 App ID、App Group、设备注册与开发 profile，设备开启 Developer Mode。Xcode 可自动签名。现场首选，团队实际条件 PENDING。 |
| TestFlight | Account Holder 为主 App 与每个扩展请求 Family Controls 分发能力并获批，检查所需 distribution profile，Archive 并上传 App Store Connect。外部测试首个构建走 TestFlight 审核。 |
| App Store / Ad Hoc | 正式 App Store 直接使用适配该渠道的分发 profile、签名、归档与审核；Ad Hoc 核查获批能力对应的 provisioning support 和设备名单。开发授权或真机调试成功只证明开发路径。 |

[开发配置](https://developer.apple.com/documentation/xcode/configuring-family-controls) · [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) · [分发 entitlement](https://developer.apple.com/documentation/familycontrols/requesting-the-family-controls-entitlement) · [TestFlight 流程](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview)

## 风险与证据状态

| 风险 | 优先级和验证 |
| --- | --- |
| 五分钟到期生效、睡觉/起床边界回调及分钟精度 | P0。跑 05 的 A02–A07 和 A13–A16，记录收到回调与实际 Shield 改变的时间。 |
| 全局策略实际覆盖与安全退出 | P0。限定为 iOS 允许限制的范围，记录系统关键入口、自身 App 和其他限制源。见 A03、A08。 |
| 开发签名设备可用性 | P0。首次 Mac 时段先跑真实授权与三个扩展，然后投入详细 UI。 |
| 硬件接口和有效指标 | 真实设备闭环必需。先做 Mock 与可替换接口，硬件联调及真实指标待队友交付。 |
| Figma 视觉与待决策逻辑 | 使用已审查的流程和组件，确认缺失状态后继续，当前视觉为参考。 |

Phase 0 已核查官方 API 文档和 Figma。以上实现方案、签名、iOS 构建及真机行为均待验证。
