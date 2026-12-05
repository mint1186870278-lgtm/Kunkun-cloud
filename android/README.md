# 困困云 Android · AND-CP01

原生 Android 工程使用 Kotlin、Compose、ViewModel、StateFlow 和 SharedPreferences。基线为 iOS 产品检查点 `1b80f56e1c264812355561cc731517ff6d5d24e9`。

- `SleepCore.kt` 负责本地时间窗口、跨午夜、五分钟截止及持久化编码。
- `Intervention.kt` 负责无障碍服务、原生全屏遮罩、AlarmManager 调度和权限状态。
- `ProductModel.kt` 和 Compose 页面负责产品导航、中英文、作息滚轮与晨报。
- `Device.kt` 提供设备接口和 Mock 实现，真实通信协议、配对方式、传输字段和指标待硬件团队确认。
- `src/test` 和 `src/androidTest` 分别包含 JVM 核心测试和 Compose 滚轮手势测试。

## Windows 构建

使用 JDK 17、Android SDK Platform 35、Build Tools 35.0.0 及 Platform Tools。Gradle Wrapper 为 8.11.1，AGP 为 8.9.2。应用 ID 为 `com.kunkuncloud.android`，版本为 `0.1.0 (1)`，minSdk 26，targetSdk 和 compileSdk 35。

从项目根目录运行以下 PowerShell 命令。按实际便携工具目录填写 JDK 和 SDK 路径，环境变量仅作用于当前进程及子进程。

```powershell
$repo = (Get-Location).Path
$tools = Join-Path $repo 'artifacts/tmp/android-toolchain'
$env:JAVA_HOME = (Get-ChildItem $tools -Directory -Filter 'jdk-*' | Select-Object -First 1).FullName
$env:ANDROID_HOME = Join-Path $tools 'sdk'
$env:ANDROID_USER_HOME = Join-Path $tools 'android-user'
$env:GRADLE_USER_HOME = Join-Path $tools 'gradle-build-home'
$env:TEMP = Join-Path $tools 'process-temp'
$env:TMP = $env:TEMP
New-Item -ItemType Directory -Force $env:TEMP, $env:ANDROID_USER_HOME
$debugKey = Join-Path $tools 'debug.keystore'
if (-not (Test-Path -LiteralPath $debugKey)) {
    & "$env:JAVA_HOME/bin/keytool.exe" -genkeypair -keystore $debugKey -storepass android -keypass android -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=Android Debug,O=Android,C=US'
}
Set-Location android
.\gradlew.bat :app:assembleDebug :app:testDebugUnitTest :app:lintDebug :app:assembleDebugAndroidTest
```

当前仓库的中文绝对路径会导致 Windows Gradle 测试进程找不到启动类。在未占用的盘符上临时执行 `subst K: "<E 盘项目绝对路径>"`，进入 `K:\` 后运行上面的构建命令。本项目的 JDK、SDK、Gradle 缓存及工作目录应都通过该盘符访问。结束后切回原目录并执行 `subst K: /D`，实际文件始终位于 E 盘。

## 安装及真机验证

1. 在用户授权连接的手机上用 `adb devices -l` 确认状态，再通过 `adb install -r` 安装 debug APK。也可在手机上手动打开 APK 并按系统安装提示操作。
2. 启动 App，保存跨午夜作息。在权限引导里由手机用户手动启用「困困云催睡」无障碍服务。Android 12 及以上按引导检查「闹钟和提醒」特殊访问权限。部分设备可能要求先由用户在应用信息页允许受限设置。
3. 在 App 内明确启用催睡，打开普通第三方 App，确认到点后出现困困云遮罩。同时确认主屏、系统设置、紧急呼叫入口和关闭服务的路径可达。
4. 点「再等五分钟」，保持停留在同一个 App，记录放行与实际复限时刻。随后切换普通 App 再试，并在起床前不足五分钟时确认解除时间被截断到起床边界。
5. 验证 Activity 离开或滑掉、锁屏后解锁、正常重启首次解锁、改时区、撤销无障碍及精确闹钟权限。单独记录系统设置中的强行停止和设备电池管理表现。
6. 使用 Mock 设备验证连接、断线、重连、晨报指标和无数据页面。Mock 的推进控制仅驱动 App 内演示，真机遮罩以系统权限和实际时间为准。

### 系统安全例外与恢复

- 困困云自身页面保持可用，以便停用或打开权限设置。Android 框架、System UI、锁屏和息屏保持畅通，用于系统导航、安全提示与设备解锁。
- 默认桌面保持可用。默认拨号器、电话、Telecom、系统紧急模块和系统紧急拨号解析结果保留，用于正常及紧急通话。
- 系统设置、无障碍设置、权限控制器和系统安装／卸载器保留，用于权限授权、撤销和卸载。系统角色按原生处理器及已知平台包识别。
- 普通应用依据包和 Activity 元数据判定，安装来源不参与。无法确认的窗口保持畅通。服务只在内存保留最近确认的应用包名和分类，不读取窗口内容、输入或界面节点。解绑、锁屏、息屏时清除旧分类。重连或解锁后依据下一条可分类窗口事件恢复，已确认的同一 App 在放行和闹钟回调中保留分类。
- 每次放行记录墙钟截止、单调时钟截止和系统启动标识。应用进程重建时丢弃原放行，作息继续从本地计划恢复。同一进程仍校验墙钟、单调时钟、系统启动标识及原作息窗口。消费记录写入失败时立即停止放行，报告存储失败并在后续刷新时重试。存储始终不可写时不能清除旧记录，进程重建仍会拒绝旧放行。精确调度或权限不可用时撤下遮罩。主动停用先撤下遮罩，再保存计划和独立停用标记，两份写入均失败时已连接的服务会自行关闭。若服务未连接且存储同时失败，页面提示用户在系统设置中撤权。

Mock 使用独立作息存储和模拟时钟，不调用真实闹钟或权限流程。退出 Mock 从真实控制器的当前快照恢复。真实设备可经 `KunkunApplication.createRealDevice()` 注入，报告须与活动适配器来源一致。

新启用先注册边界闹钟，再保存受停用标记保护的计划，最后清除停用标记以提交。启用失败后尝试取消闹钟，取消失败则在后续刷新时重试。晨报确认成功保存后即可关闭，闹钟或权限失败仍通过干预状态显示。

既有整组放行、到期允许再次申请以及遮罩「晚安」回主屏均保留为暂定行为，仍按产品交接确认。目标手机需验证 Doze、重连、重启、紧急入口、预装普通应用和其他安全界面。
