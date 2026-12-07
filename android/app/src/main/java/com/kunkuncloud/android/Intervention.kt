package com.kunkuncloud.android

import android.app.AlarmManager
import android.app.Application
import android.app.KeyguardManager
import android.app.PendingIntent
import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.PictureDrawable
import android.os.Build
import android.provider.Settings
import android.telecom.TelecomManager
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.caverock.androidsvg.SVG
import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

private const val BoundaryAction = "com.kunkuncloud.android.BOUNDARY"

open class KunkunApplication : Application() {
    val intervention by lazy { Intervention(this) }

    // Inject the Real adapter and its transport configuration here after the hardware contract is agreed.
    open fun createRealDevice(): DeviceService? = null
}

internal val Context.intervention get() = (applicationContext as KunkunApplication).intervention

class Intervention(private val context: Context) {
    private val preferences = context.getSharedPreferences("sleep-settings", Context.MODE_PRIVATE)
    private val stopPreferences = context.getSharedPreferences("sleep-stop-guard", Context.MODE_PRIVATE)
    private val alarms = context.getSystemService(AlarmManager::class.java)
    private val alarm = PendingIntent.getBroadcast(context, 0,
        Intent(context, BoundaryReceiver::class.java).setAction(BoundaryAction),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    private var service: BedtimeService? = null
    val controller = PlanController(
        PlanCodec.decode(preferences.getString("plan", null)), ::reading,
        { Access(service != null && serviceEnabled(), exact()) },
        { preferences.edit().putString("plan", PlanCodec.encode(it)).commit() },
        ::replaceAlarm, { stopPreferences.edit().putBoolean("stopped", it).commit() },
        stopPreferences.getBoolean("stopped", false)
    )

    var chinese: Boolean
        get() = preferences.getBoolean("chinese", java.util.Locale.getDefault().language == "zh")
        set(value) { preferences.edit().putBoolean("chinese", value).apply() }

    fun connect(value: BedtimeService?) {
        service = value
        refresh(force = true)
    }

    fun refresh(force: Boolean = false) {
        if (!serviceEnabled() && controller.state.value.plan?.interventionEnabled == true) stop()
        else controller.refresh(force)
    }

    fun stop(): PlanResult {
        service?.releaseOverlay()
        val result = controller.stop()
        if (controller.requiresServiceDisable()) service?.disableSelf()
        return result
    }

    private fun reading() = ClockReading(Instant.now(), ZoneId.systemDefault(),
        android.os.SystemClock.elapsedRealtime(), Settings.Global.getInt(
            context.contentResolver, Settings.Global.BOOT_COUNT, -1).takeIf { it >= 0 })

    private fun replaceAlarm(boundary: Boundary?): Boolean = try {
        alarms.cancel(alarm)
        if (boundary != null) {
            val type = if (boundary.elapsed) AlarmManager.ELAPSED_REALTIME_WAKEUP else AlarmManager.RTC_WAKEUP
            alarms.setExactAndAllowWhileIdle(type, boundary.atMillis, alarm)
        }
        true
    } catch (_: SecurityException) {
        false
    }

    private fun serviceEnabled(): Boolean = Settings.Secure.getString(
        context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
    ).orEmpty().split(':').any { ComponentName.unflattenFromString(it) == ComponentName(context, BedtimeService::class.java) }

    private fun exact(): Boolean = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()
}

class BoundaryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            BoundaryAction, Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED, AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED ->
                context.intervention.refresh(force = true)
        }
    }
}

class BedtimeService : AccessibilityService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val windowManager by lazy { getSystemService(WindowManager::class.java) }
    private val foreground = ForegroundState()
    private var ordinaryPackage: String? = null
    private var overlay: View? = null
    private var renderedSecond = false
    private var registered = false
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_SCREEN_OFF -> releaseOverlay()
                Intent.ACTION_USER_PRESENT -> Unit
                else -> return
            }
            intervention.refresh()
            update(intervention.controller.state.value)
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        releaseOverlay()
        if (!registered) {
            val filter = IntentFilter().apply { addAction(Intent.ACTION_SCREEN_OFF); addAction(Intent.ACTION_USER_PRESENT) }
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(screen, filter, Context.RECEIVER_NOT_EXPORTED)
            else registerReceiver(screen, filter)
            registered = true
            scope.launch { intervention.controller.state.collect { update(it) } }
        }
        intervention.connect(this)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val owner = event.packageName?.toString()
        val name = event.className?.toString()
        if (owner == packageName && name != MainActivity::class.java.name) return
        if (getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
            releaseOverlay()
            return
        }
        val safety = owner != null && isSafetyPackage(owner)
        val isActivity = owner != null && name != null && !safety && runCatching {
            packageManager.getActivityInfo(ComponentName(owner, name), 0)
        }.isSuccess
        val evidence = classifyWindow(safety, isActivity, owner != null && owner == ordinaryPackage)
        foreground.observe(evidence)
        ordinaryPackage = when (evidence) {
            WindowEvidence.OrdinaryActivity -> owner
            WindowEvidence.Transient -> ordinaryPackage
            else -> null
        }
        intervention.refresh()
        update(intervention.controller.state.value)
    }

    private fun isSafetyPackage(owner: String): Boolean {
        if (owner == packageName || owner in coreSafetyPackages) return true
        if (owner == getSystemService(TelecomManager::class.java)?.defaultDialerPackage) return true
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        if (owner == packageManager.resolveActivity(home, 0)?.activityInfo?.packageName) return true
        return safetyIntents.any { intent ->
            packageManager.queryIntentActivities(intent, android.content.pm.PackageManager.MATCH_SYSTEM_ONLY)
                .any { it.activityInfo.packageName == owner }
        }
    }

    private val coreSafetyPackages = setOf(
        "android", "com.android.systemui", "com.android.settings", "com.android.phone",
        "com.android.server.telecom", "com.android.emergency", "com.android.permissioncontroller",
        "com.google.android.permissioncontroller", "com.android.packageinstaller", "com.google.android.packageinstaller"
    )
    private val safetyIntents = listOf(
        Intent(Settings.ACTION_SETTINGS), Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS),
        Intent("android.intent.action.DIAL_EMERGENCY"),
        Intent(Intent.ACTION_UNINSTALL_PACKAGE, android.net.Uri.parse("package:" + packageName)),
        Intent(Intent.ACTION_INSTALL_PACKAGE, android.net.Uri.parse("content://" + packageName))
    )

    fun releaseOverlay() {
        foreground.reset()
        ordinaryPackage = null
        hide()
    }

    private fun update(state: InterventionState) {
        val keyguard = getSystemService(KeyguardManager::class.java)
        if (!foreground.ordinary || keyguard.isKeyguardLocked ||
            !getSystemService(android.os.PowerManager::class.java).isInteractive ||
            state.restriction != Restriction.Restricted) {
            hide()
            return
        }
        if (overlay != null && renderedSecond == state.resumedAfterUnlock) return
        hide()
        val view = reminderView(state.resumedAfterUnlock)
        val layout = WindowManager.LayoutParams(-1, -1, WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE, PixelFormat.OPAQUE)
        runCatching { windowManager.addView(view, layout) }.onSuccess {
            overlay = view
            renderedSecond = state.resumedAfterUnlock
        }
    }

    private fun hide() {
        overlay?.let { runCatching { windowManager.removeViewImmediate(it) } }
        overlay = null
    }

    override fun onInterrupt() { releaseOverlay() }
    override fun onUnbind(intent: Intent?): Boolean {
        releaseOverlay()
        intervention.connect(null)
        return super.onUnbind(intent)
    }
    override fun onDestroy() {
        releaseOverlay()
        intervention.connect(null)
        if (registered) unregisterReceiver(screen)
        scope.cancel()
        super.onDestroy()
    }

    private fun reminderView(second: Boolean): View {
        val zh = intervention.chinese
        fun label(en: String, cn: String) = if (zh) cn else en
        fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
        val ink = Color.rgb(28, 31, 28)
        val paper = Color.rgb(250, 250, 249)
        val subdued = Color.rgb(99, 102, 99)
        val bodyFont = resources.getFont(if (zh) R.font.chinese_body else R.font.english_body)
        val mediumFont = resources.getFont(if (zh) R.font.chinese_medium else R.font.english_medium)
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            val top = (resources.configuration.screenHeightDp * 142 / 852 - 20).coerceIn(16, 122)
            setPadding(dp(28), dp(top), dp(28), dp(24))
        }
        val art = ImageView(this).apply {
            setLayerType(View.LAYER_TYPE_SOFTWARE, null)
            scaleType = ImageView.ScaleType.FIT_CENTER
            val artwork = if (second) "second" else "reminder"
            setImageDrawable(PictureDrawable(SVG.getFromAsset(assets, "art/$artwork.svg").renderToPicture()))
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        content.addView(art, LinearLayout.LayoutParams(-1, dp(300)))
        fun text(value: String, size: Float, title: Boolean = false) {
            content.addView(TextView(this).apply {
                this.text = value
                textSize = size
                gravity = Gravity.CENTER
                includeFontPadding = false
                setTextColor(if (!title && second) subdued else ink)
                typeface = if (title) resources.getFont(if (zh) R.font.chinese_bold else R.font.english_title) else bodyFont
                if (title) {
                    val lineHeight = android.util.TypedValue.applyDimension(
                        android.util.TypedValue.COMPLEX_UNIT_SP, 44.8f, resources.displayMetrics)
                    setLineSpacing(lineHeight - paint.fontSpacing, 1f)
                }
                setPadding(0, dp(if (title) 26 else 12), 0, dp(if (title) 14 else 24))
            })
        }
        fun action(value: String, primary: Boolean = false, invoke: () -> Unit) {
            content.addView(Button(this).apply {
                text = value
                isAllCaps = false
                typeface = if (primary) mediumFont else bodyFont
                textSize = if (primary) 18f else 17f
                stateListAnimator = null
                if (!primary) paintFlags = paintFlags or android.graphics.Paint.UNDERLINE_TEXT_FLAG
                setTextColor(if (primary) Color.WHITE else subdued)
                background = GradientDrawable().apply {
                    setColor(if (primary) ink else paper)
                    cornerRadius = dp(28).toFloat()
                }
                setOnClickListener { invoke() }
            }, LinearLayout.LayoutParams(-1, dp(if (primary) 56 else 48)))
        }
        text(if (second) label("Ready now?", "现在可以睡了吗？") else label("It's time\nfor bed.", "该睡觉啦。"), 35f, true)
        text(if (second) label("Your five minutes are up.", "五分钟到啦。") else label("You've done enough today.", "今天已经很努力了。"), 17f)
        action(label("Good night", "晚安"), true) {
            releaseOverlay()
            performGlobalAction(GLOBAL_ACTION_HOME)
        }
        fun showFailure() {
            android.widget.Toast.makeText(this,
                label("Could not complete the change. Check bedtime settings.", "未能完成变更，请检查催睡设置。"),
                android.widget.Toast.LENGTH_LONG).show()
        }
        action(label("5 more minutes", "再等五分钟")) {
            if (intervention.controller.unlock() != PlanResult.Success) showFailure()
        }
        action(label("Stop bedtime intervention", "停用催睡限制")) {
            if (intervention.stop() != PlanResult.Success) showFailure()
        }
        action(label("Accessibility settings", "无障碍设置")) {
            releaseOverlay()
            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        return ScrollView(this).apply {
            isFillViewport = true
            setBackgroundColor(paper)
            addView(content)
        }
    }
}
