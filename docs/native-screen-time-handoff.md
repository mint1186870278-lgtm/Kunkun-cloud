# CP01-B · Mac 与 iPhone 交接

## 构建和签名前置

使用 Xcode 16.4 或兼容版本，安装 iOS SDK。工程当前最低 iOS 16。打开根目录的 `KunkunCloud.xcodeproj`，选择共享 `KunkunCloud` scheme。本地 `KunkunCore` 包从同一检出解析。无签名命令如下。

```sh
xcodebuild -version
xcodebuild -showsdks
xcodebuild -list -project KunkunCloud.xcodeproj
xcodebuild -project KunkunCloud.xcodeproj -scheme KunkunCloud \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath .build/ios CODE_SIGNING_ALLOWED=NO build
swift test
```

开发团队另行授权后，在四个 targets 设置同一 Team，替换项目设置 `KUNKUN_BUNDLE_PREFIX`、`KUNKUN_APP_GROUP` 的占位值。主 App 和三个扩展各有唯一且已注册的 Bundle ID，扩展 ID 继承主 App 前缀。为四个 App ID 配置 Family Controls 开发权限及相同 App Group。验证实际签名中 Family Controls 与 App Group 权限，并准备注册的 iPhone、开发 profile、Developer Mode 与相容 Xcode。CI 只验证无签名 arm64 iOS 构建与三扩展嵌入。

## Spike 运行顺序

1. 使用可恢复的测试 iPhone，先确认 Settings 的 Screen Time Access 和设备紧急入口可达。打开技术验证页，选择 System，申请个人授权。授权初始状态可能是 `notDetermined`，已授权的用户可用同一按钮复核。后台扩展按已启用计划和实际注册活动工作，系统负责权限撤销及屏蔽执行。
2. 设置至少 15 分钟的合法夜窗，App 不在前台时验证第三方 App 的系统 Shield。运行一轮跨午夜，再跑一轮接近起床的放行，记录首次活动时刻与解除时刻。若系统解析的区间与当地作息不一致，App 会拒绝注册。
3. 启用 A、选择放行作用域，让测试 App 展示 Shield 并点击临时放行，或用技术页的整组按钮。记录主夜窗、注册时间、截止、实际回调与复限时间。分别测试持续使用同一个 App、切换 App、锁屏闲置、强退主 App、重启首次解锁前后。至少一轮复限前不返回困困云。回到测试页可能触发补偿，需和自主恢复证据分开记录。
4. 单独换选 B 重跑。A 在截止时启动一次性至少 15 分钟窗口；B 为合法 20 分钟窗口，使用结束前 15 分钟预警。取整到秒用于验证系统时间组件，业务截止以实际请求时间加五分钟和起床边界的较早者为准。一次只注册一个放行活动。拒绝、连续点击、作用域不匹配、调度失败，以及临近起床都应记录。
5. 验证 App 内安全退出和撤销、Settings 外部撤销、已启用夜窗改期以及时间/时区变化。保留旧计划或撤销后的状态、版本与设备日志，确认回调没有覆盖新状态。Shield 次按钮关闭当前受限 App。如果困困云也被系统屏蔽或共享存储无法打开，使用系统 Settings 中的授权撤销；避免实际发起紧急通话。

录入 iOS 版本、测试机、构建 SHA、候选策略、作用域、前后台/锁屏状态及实测延迟，使用技术页共享事件或 Console 中的 `KunkunCloud` 日志。停止时清理困困云自己的 named store 与活动，保留已保存作息。演示机装不上或安全退出未验证时，不启用设备限制。

## 接入与证据

- 主 App 使用 `SystemScreenTimeService` 做异步个人授权，调用 `NativeScreenTime` 共享协调器。CP01-A 同步 Mock 接口继续用于模拟；系统调度与 App Group 生命周期由原生协调器统一维护。
- 计划与放行使用唯一活动名，事务锁只用于读取、持久化和写入 named store。注册与取消活动在锁外。放行先记录待提交状态，再注册恢复活动，提交成功后才清除或缩小 Shield 范围。晨报不进入 App Group。
- App Group 持久化、回调延迟、外部撤销、首次解锁前状态、跨午夜及作用域可用性，均为真机 **NOT_RUN**。未确认的放行重复次数、续期、Good night 与 Snooze、改期行为不作为正式产品规则。此入口在有效放行时拒绝重设，测试参数由操作者显式启用。

[授权读取](https://developer.apple.com/documentation/familycontrols/authorizationcenter/authorizationstatus) · [监控区间下限](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter/monitoringerror/intervaltooshort) · [回调时机](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/nextinterval) · [Family Controls 配置](https://developer.apple.com/documentation/xcode/configuring-family-controls)
