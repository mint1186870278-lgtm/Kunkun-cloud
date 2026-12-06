package com.kunkuncloud.android

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.graphics.Bitmap
import android.graphics.Canvas as AndroidCanvas
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.compose.BackHandler
import androidx.activity.viewModels
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.caverock.androidsvg.SVG
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

internal val Paper = Color(0xFFFAFAF9)
internal val Ink = Color(0xFF1C1F1C)
internal val WheelAdjacent = Color(0xFF757875)
internal val WheelRegular = FontFamily(Font(R.font.english_body))
internal val WheelMedium = FontFamily(Font(R.font.english_medium))
private val titleEnglish = FontFamily(Font(R.font.english_title, FontWeight.Bold))
private val wordmarkFont = FontFamily(Font(R.font.dynapuff_semibold))
private val displayLineHeight = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None)
private val SecondaryInk = Color(0xFF636663)
private val SheetScrim = Color(0xFFDADAD7)
private val SheetHandle = Color(0xFFC9CCC7)
private val ChineseMedium = FontFamily(Font(R.font.chinese_medium))
private val ChineseBold = FontFamily(Font(R.font.chinese_bold))
private val EnglishBold = FontFamily(Font(R.font.english_bold))
private val bodyChinese = FontFamily(Font(R.font.chinese_body))

class MainActivity : ComponentActivity() {
    private val model by viewModels<ProductModel>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val state by model.session.state.collectAsStateWithLifecycle()
            MaterialTheme(colorScheme = lightColorScheme(background = Paper, surface = Paper, primary = Ink, onSurface = Ink)) {
                ProductScreen(state, model.session,
                    accessibility = {
                        if (!model.session.state.value.mock) startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    },
                    alarms = {
                        if (!model.session.state.value.mock && Build.VERSION.SDK_INT >= 31) {
                            startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                Uri.parse("package:$packageName")))
                        }
                    })
            }
        }
    }

    override fun onResume() {
        super.onResume()
        model.session.refresh()
    }
}

@Composable
private fun ProductScreen(state: ProductState, model: ProductSession, accessibility: () -> Unit, alarms: () -> Unit) {
    fun t(en: String, zh: String) = state.text(en, zh)
    var menu by remember { mutableStateOf(false) }
    val bodyFont = if (state.chinese) bodyChinese else WheelRegular
    val type = MaterialTheme.typography
    BackHandler(state.page in listOf(Page.Wake, Page.Permissions, Page.Report, Page.NoData)) {
        when (state.page) {
            Page.Wake -> model.navigate(Page.Bedtime)
            Page.Permissions -> model.returnToMonitoring()
            else -> model.closeReport()
        }
    }
    MaterialTheme(typography = type.copy(
        bodyLarge = type.bodyLarge.copy(fontFamily = bodyFont, letterSpacing = 0.sp),
        bodyMedium = type.bodyMedium.copy(fontFamily = bodyFont, letterSpacing = 0.sp),
        labelLarge = type.labelLarge.copy(fontFamily = if (state.chinese) ChineseMedium else WheelMedium,
            letterSpacing = 0.sp)
    )) {
        val connection = state.page in setOf(Page.Connect, Page.Searching, Page.Connected)
        val background = when (state.page) {
            Page.Welcome, Page.Bedtime -> Color.White
            Page.Connect, Page.Searching, Page.Connected -> SheetScrim
            else -> Paper
        }
        Box(Modifier.fillMaxSize().background(background)) {
            if (connection) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                .windowInsetsBottomHeight(WindowInsets.safeDrawing).background(Paper))
            Column(Modifier.fillMaxSize().safeDrawingPadding()) {
                val issue = state.error ?: state.system.failure
                if (issue != null && issue != PlanResult.Success) {
                    val message = when (issue) {
                        PlanResult.InvalidSchedule -> t("Choose a sleep window at least 15 minutes long.", "作息间隔至少为 15 分钟。")
                        PlanResult.PermissionUnavailable -> t("Bedtime intervention is paused. Check permissions.", "催睡已暂停，请检查权限。")
                        PlanResult.StorageFailed -> t("Could not save the change. For a safe stop, disable Kunkun in Accessibility settings.", "无法保存变更。如需停用，请在无障碍设置中关闭困困云。")
                        PlanResult.SchedulingFailed -> t("Could not schedule the next boundary. Intervention is paused.", "无法安排下次作息事件，催睡已暂停。")
                        PlanResult.Success -> ""
                    }
                    Text(message, Modifier.padding(start = 28.dp, end = 28.dp, top = 48.dp, bottom = 4.dp), color = MaterialTheme.colorScheme.error)
                }
                key(state.page) {
                    when (state.page) {
                        Page.Welcome -> Hero(state, "welcome", t("A little better\nsleep.", "今晚，\n睡个好觉。"),
                            t("Your little bedtime companion.", "你的睡前小伙伴。"), t("Get started", "开始"),
                            "start", { model.navigate(Page.Connect) }, wordmark = true)
                        Page.Connect -> ConnectionSheet(state, "connection-ready", t("Connect Kunkun", "连接困困云"),
                            if (state.hasDevice) t("Connect", "连接") else t("Connect Mock device", "连接模拟设备"),
                            "connectDevice", { if (state.hasDevice) model.connect() else model.enterMock() },
                            skip = t("Set up bedtime without a device", "先设定作息") to model::nextSetup)
                        Page.Searching -> ConnectionSheet(state, "connection-finding", t("Finding Kunkun...", "正在寻找困困云…"),
                            t("Searching...", "搜索中…"), "searching", {}, enabled = false)
                        Page.Connected -> ConnectionSheet(state, "connection-done", t("We're connected!", "已连接"),
                            t("Continue", "继续"), "connectedContinue", model::nextSetup)
                        Page.Disconnected, Page.Failed -> Hero(state, "disconnect", t("Let's\nreconnect.", "重新连上吧。"),
                            if (state.page == Page.Failed) t("Connection failed", "连接失败") else t("Device disconnected", "设备已断开"),
                            t("Reconnect", "重新连接"), "reconnect", model::connect,
                            secondary = t("Continue without a device", "暂不连接") to model::nextSetup)
                        Page.Bedtime, Page.Wake -> {
                            val bed = state.page == Page.Bedtime
                            var settled by remember { mutableStateOf(false) }
                            Hero(state, if (bed) "drowsy" else "wake",
                                if (bed) t("When shall we\ngo to sleep?", "我们几点\n睡觉呢？")
                                else t("When shall we\nwake up?", "我们几点\n起床呢？"),
                                null,
                                if (bed) t("Set bedtime", "设定睡觉时间") else t("Set wake-up time", "设定起床时间"),
                                if (bed) "setBedtime" else "setWake",
                                { if (bed) model.navigate(Page.Wake) else model.save() },
                                enabled = settled, wheel = {
                                    TimeWheel(if (bed) state.bedtime else state.wakeTime, state.chinese, { settled = it }) { field, value ->
                                        model.updateTime(bed, field, value)
                                    }
                                })
                        }
                        Page.Permissions -> Column(Modifier.padding(start = 28.dp, end = 28.dp, top = 48.dp).verticalScroll(rememberScrollState()),
                            verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            Heading(t("Bedtime permissions", "催睡权限"), state.chinese)
                            Text(t("Allow accessibility to show the bedtime reminder over ordinary apps. Kunkun uses the foreground app identifier and can be turned off at any time.",
                                "开启无障碍后，困困云可在普通应用上显示催睡界面。仅使用前台应用标识，可随时停用。"))
                            Primary(t("Accessibility settings", "无障碍设置"), "openAccessibility", true, accessibility, outlined = true)
                            Text(t("Accessibility service", "无障碍服务") + if (state.system.serviceConnected) t(" · Connected", " · 已连接") else t(" · Disabled", " · 未启用"))
                            if (!state.system.exactAlarm) {
                                Text(t("Allow alarms and reminders for bedtime, unlock expiry and wake-up.", "允许闹钟和提醒，以便在睡觉、解锁到期和起床时更新状态。"))
                                Primary(t("Alarm access", "闹钟权限"), "openAlarms", true, alarms, outlined = true)
                            }
                            Primary(t("Enable bedtime intervention", "启用催睡限制"), "enableIntervention",
                                state.system.serviceConnected && state.system.exactAlarm, model::enable)
                            TextButton(onClick = model::returnToMonitoring, modifier = Modifier.testTag("skipPermissions")) {
                                Text(t("Continue without intervention", "暂不启用催睡限制"))
                            }
                        }
                        Page.Monitoring -> Hero(state, "monitor", t("I'll be here.", "我会陪着你。"),
                            if (state.system.active)
                                t("● Bedtime · ", "● 睡觉时间 · ") + state.bedtime
                            else t("Schedule saved · Intervention off", "作息已保存 · 催睡未启用"),
                            t("Edit bedtime", "修改睡觉时间"), "editBedtime", { model.navigate(Page.Bedtime) }, outlined = true)
                        Page.Reminder, Page.SecondReminder -> {
                            val second = state.page == Page.SecondReminder
                            Hero(state, if (second) "second" else "reminder",
                                if (second) t("Ready now?", "现在可以睡了吗？") else t("It's time\nfor bed.", "该睡觉啦。"),
                                if (second) t("Your five minutes are up.", "五分钟到啦。") else t("You've done enough today.", "今天已经很努力了。"),
                                t("Good night", "晚安"), "goodNight", model::dismissReminder,
                                secondary = if (model.isPreview) t("5 more minutes", "再等五分钟") to model::previewUnlock else null)
                        }
                        Page.Snoozed -> Hero(state, "snoozed", t("Five more\nminutes.", "再等五分钟。"),
                            state.system.plan?.unlock?.deadline?.atZone(ZoneId.systemDefault())?.toLocalTime()?.let {
                                val time = it.format(DateTimeFormatter.ofPattern("HH:mm"))
                                t("See you at ${time}.", "${time} 再见。")
                            }, t("Good night", "晚安"), "snoozed", model::dismissReminder)
                        Page.Report -> state.report?.let { MorningReport(state, it, model::closeReport) }
                        Page.NoData -> Hero(state, "empty", t("A fresh start\ntonight.", "今晚再试试吧。"),
                            t("No sleep data recorded", "昨晚未记录到睡眠数据"), t("See you tonight", "今晚见"), "closeReport", model::closeReport)
                    }
                }
            }
            Row(Modifier.align(Alignment.TopCenter).statusBarsPadding().fillMaxWidth().padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(if (state.mock) t("Mock demo", "模拟演示") else "", Modifier.weight(1f), color = Ink)
                Box {
                    TextButton(onClick = { menu = true }, modifier = Modifier.testTag("productControls")) {
                        Text("⋯", fontSize = 24.sp, modifier = Modifier.semantics { contentDescription = t("Options", "选项") })
                    }
                    DropdownMenu(menu, onDismissRequest = { menu = false }) {
                        fun select(action: () -> Unit) { menu = false; action() }
                        DropdownMenuItem(text = { Text(t("简体中文", "English")) }, onClick = { select(model::toggleLanguage) })
                        if (state.mock) {
                            DropdownMenuItem(text = { Text(t("Exit Mock · Return to system", "退出模拟 · 返回系统模式")) },
                                onClick = { select(model::exitMock) })
                        } else {
                            DropdownMenuItem(text = { Text(t("Enter Mock demo", "进入模拟演示")) },
                                onClick = { select(model::enterMock) })
                            if (state.system.plan != null)
                                DropdownMenuItem(text = { Text(t("Bedtime permissions", "催睡权限")) },
                                    onClick = { select { model.navigate(Page.Permissions) } })
                        }
                        if (state.system.plan?.interventionEnabled == true) {
                            DropdownMenuItem(text = { Text(if (state.mock) t("Stop Mock intervention", "停用模拟催睡")
                                else t("Stop bedtime intervention", "停用催睡限制")) }, onClick = { select(model::stop) })
                        }
                        if (state.mock && state.page == Page.Monitoring) {
                            DropdownMenuItem(text = { Text(t("Advance to bedtime", "推进到睡觉时间")) },
                                onClick = { select(model::previewBedtime) })
                            DropdownMenuItem(text = { Text(t("Simulate disconnection", "模拟断线")) },
                                onClick = { select(model::disconnectMock) })
                            DropdownMenuItem(text = { Text(t("Wake with report", "起床并显示晨报")) },
                                onClick = { select { model.showReport() } })
                            DropdownMenuItem(text = { Text(t("Wake without data", "起床但无数据")) },
                                onClick = { select { model.showReport(withData = false) } })
                        }
                        if (model.isPreview && state.page == Page.Snoozed)
                            DropdownMenuItem(text = { Text(t("Advance five minutes", "推进至五分钟到期")) },
                                onClick = { select(model::previewExpiry) })
                    }
                }
            }
        }
    }
}

@Composable
internal fun Heading(text: String, zh: Boolean) {
    Text(text, color = Ink, fontSize = 35.sp, lineHeight = 44.8.sp,
        fontFamily = if (zh) ChineseBold else titleEnglish,
        fontWeight = if (zh) null else FontWeight.Bold, textAlign = TextAlign.Center,
        style = LocalTextStyle.current.copy(lineHeightStyle = displayLineHeight))
}

private data class HeroGeometry(
    val artTop: Float = 142f, val width: Float = 320f, val height: Float = 300f,
    val titleTop: Float = 468f, val subtitleTop: Float = 595f, val buttonTop: Float = 746f
)

private fun heroGeometry(page: Page) = when (page) {
    Page.Bedtime -> HeroGeometry(149.5f, 308f, 173f, 353.5f)
    Page.Wake -> HeroGeometry(153.34f, 230f, 165.313f, 353.5f)
    Page.Monitoring -> HeroGeometry(titleTop = 497.5f, subtitleTop = 657f)
    Page.Disconnected, Page.Failed -> HeroGeometry(155f, 320f, 280f)
    Page.NoData -> HeroGeometry(205f, 320f, 230f)
    Page.Reminder, Page.Snoozed -> HeroGeometry(buttonTop = 710f)
    Page.SecondReminder -> HeroGeometry(titleTop = 490f, buttonTop = 710f)
    else -> HeroGeometry()
}

@Composable
private fun Hero(state: ProductState, art: String, title: String, subtitle: String?, button: String, tag: String,
                 action: () -> Unit, enabled: Boolean = true, outlined: Boolean = false, wordmark: Boolean = false,
                 secondary: Pair<String, () -> Unit>? = null, wheel: (@Composable () -> Unit)? = null) {
    val g = heroGeometry(state.page)
    val density = LocalDensity.current
    val insets = WindowInsets.safeDrawing
    val topInset = with(density) { insets.getTop(this).toDp() }
    val bottomInset = with(density) { insets.getBottom(this).toDp() }
    val status = state.page in setOf(Page.Disconnected, Page.Failed, Page.NoData, Page.Snoozed, Page.SecondReminder)
    val description: @Composable () -> Unit = {
        subtitle?.let {
            Text(it, color = if (status) SecondaryInk else Ink, textAlign = TextAlign.Center,
                fontSize = if (status || outlined) 18.sp else 17.sp,
                lineHeight = if (status || outlined) 25.2.sp else 23.8.sp)
        }
    }
    val actions: @Composable () -> Unit = {
        Primary(button, tag, enabled, action, outlined)
        secondary?.let { (label, callback) -> SecondaryAction(label, callback) }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        if (maxHeight < 645.dp || density.fontScale > 1.25f || state.error != null || state.system.failure != null) {
            Column(Modifier.fillMaxSize().padding(horizontal = 28.dp).padding(top = 44.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    if (wordmark) Wordmark()
                    Art(art, Modifier.widthIn(max = (g.width * .75f).dp).fillMaxWidth().aspectRatio(g.width / g.height))
                    Heading(title, state.chinese)
                    description()
                    wheel?.invoke()
                }
                actions()
                Spacer(Modifier.height(16.dp))
            }
        } else {
            val viewport = maxHeight + topInset + bottomInset
            val scale = minOf(1f, viewport / 852.dp, maxWidth / 393.dp)
            fun y(value: Float) = ((viewport - 852.dp * scale) / 2 - topInset + value.dp * scale).coerceAtLeast(0.dp)
            if (wordmark) Box(Modifier.align(Alignment.TopCenter).padding(top = y(78f))) { Wordmark() }
            Art(art, Modifier.align(Alignment.TopCenter).padding(top = y(g.artTop))
                .size((g.width * scale).dp, (g.height * scale).dp))
            Box(Modifier.align(Alignment.TopCenter).padding(top = y(g.titleTop)).padding(horizontal = 24.dp)) {
                Heading(title, state.chinese)
            }
            Box(Modifier.align(Alignment.TopCenter).padding(top = y(g.subtitleTop)).padding(horizontal = 24.dp)) {
                description()
            }
            if (wheel != null) Box(Modifier.align(Alignment.TopCenter).padding(top = y(514f)).padding(horizontal = 28.dp)) {
                wheel()
            }
            val extraAction = if (secondary != null && g.buttonTop == 746f) 44.dp else 0.dp
            Column(Modifier.align(Alignment.TopCenter).padding(top = (y(g.buttonTop) - extraAction).coerceAtLeast(0.dp))
                .padding(horizontal = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) { actions() }
        }
    }
}

@Composable
private fun Wordmark() {
    Text("kunkun.", fontFamily = wordmarkFont, fontSize = 25.sp, lineHeight = 30.sp, color = Ink,
        style = LocalTextStyle.current.copy(lineHeightStyle = displayLineHeight))
}

@Composable
private fun ConnectionSheet(state: ProductState, art: String, title: String, action: String, tag: String,
                            onAction: () -> Unit, enabled: Boolean = true, skip: Pair<String, () -> Unit>? = null) {
    val density = LocalDensity.current
    val insets = WindowInsets.safeDrawing
    val bottomInset = with(density) { insets.getBottom(this).toDp() }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
            .background(Paper, RoundedCornerShape(topStart = 32.dp, topEnd = 32.dp))
            .padding(start = 28.dp, end = 28.dp, top = 19.dp, bottom = (50.dp - bottomInset).coerceAtLeast(16.dp)),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.size(44.dp, 4.dp).background(SheetHandle, RoundedCornerShape(2.dp)))
            Spacer(Modifier.height(24.dp))
            Art(art, Modifier.size(48.dp))
            Spacer(Modifier.height(24.dp))
            Text(title, color = Ink, fontFamily = if (state.chinese) ChineseBold else EnglishBold,
                fontSize = 28.sp, lineHeight = 39.sp, textAlign = TextAlign.Center)
            Spacer(Modifier.height(24.dp))
            Primary(action, tag, enabled, onAction, showsProgress = !enabled)
            skip?.let { (label, callback) -> SecondaryAction(label, callback) }
        }
    }
}

@Composable
private fun SecondaryAction(label: String, action: () -> Unit) {
    TextButton(onClick = action) {
        Text(label, color = SecondaryInk, fontSize = 17.sp, lineHeight = 23.8.sp,
            textAlign = TextAlign.Center, textDecoration = TextDecoration.Underline)
    }
}

@Composable
internal fun Primary(text: String, tag: String, enabled: Boolean, action: () -> Unit,
                     outlined: Boolean = false, showsProgress: Boolean = false) {
    val modifier = Modifier.widthIn(max = 337.dp).fillMaxWidth().heightIn(min = 56.dp).testTag(tag)
    val shape = RoundedCornerShape(28.dp)
    val content: @Composable RowScope.() -> Unit = { Text(text, fontSize = 18.sp, textAlign = TextAlign.Center) }
    if (outlined) OutlinedButton(onClick = action, enabled = enabled, modifier = modifier, shape = shape,
        border = BorderStroke(1.25.dp, Ink), content = content)
    else Button(onClick = action, enabled = enabled, modifier = modifier, shape = shape,
        colors = ButtonDefaults.buttonColors(containerColor = Ink, contentColor = Color.White,
            disabledContainerColor = if (showsProgress) Ink else Color(0xFFA9ABA8), disabledContentColor = Color.White), content = content)
}

@Composable
internal fun Art(name: String, modifier: Modifier) {
    val assets = LocalContext.current.assets
    val bitmap = remember(assets, name) {
        val picture = SVG.getFromAsset(assets, "art/$name.svg").renderToPicture()
        Bitmap.createBitmap(picture.width * 2, picture.height * 2, Bitmap.Config.ARGB_8888).apply {
            val canvas = AndroidCanvas(this)
            canvas.scale(2f, 2f)
            canvas.drawPicture(picture)
        }.asImageBitmap()
    }
    Image(bitmap, contentDescription = null, modifier = modifier)
}

@Composable
private fun MorningReport(state: ProductState, report: SleepReport, close: () -> Unit) {
    fun t(en: String, zh: String) = state.text(en, zh)
    val data = report.data
    val formatter = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT).withZone(ZoneId.of(report.timeZone))
    val body = if (state.chinese) bodyChinese else WheelRegular
    val medium = if (state.chinese) ChineseMedium else WheelMedium
    val density = LocalDensity.current
    val insets = WindowInsets.safeDrawing
    val topInset = with(density) { insets.getTop(this).toDp() }
    val bottomInset = with(density) { insets.getBottom(this).toDp() }
    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.weight(1f).widthIn(max = 337.dp).fillMaxWidth().verticalScroll(rememberScrollState())
            .testTag("morningReport").padding(top = (79.dp - topInset).coerceAtLeast(28.dp), bottom = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Art("morning", Modifier.widthIn(max = 230.dp).fillMaxWidth().aspectRatio(230f / 165.313f))
            Spacer(Modifier.height(20.dp))
            Heading(t("Good morning", "早上好"), state.chinese)
            Spacer(Modifier.height(8.dp))
            Text(t("Last night", "昨晚"), color = SecondaryInk, fontFamily = body, fontSize = 17.sp)
            if (report.source == DeviceSource.Mock) Text(t("Mock sleep data", "模拟睡眠数据"),
                color = SecondaryInk, fontFamily = body, fontSize = 12.sp)
            Spacer(Modifier.height(26.dp))
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(t("Time asleep", "睡眠时长"), color = SecondaryInk, fontFamily = body, fontSize = 17.sp)
                val hours = data.seconds / 3600
                val minutes = data.seconds % 3600 / 60
                Text(t("${hours}h ${minutes}m", "${hours}小时${minutes}分"),
                    color = Ink, fontFamily = medium, fontSize = 38.sp, lineHeight = 48.sp)
                Spacer(Modifier.height(8.dp))
                SleepTimeline(data, t("Awake", "清醒"), t("Asleep", "睡眠"), formatter)
                Spacer(Modifier.height(4.dp))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Timestamp(t("Fell asleep", "入睡时间"), formatter.format(data.fellAsleep), Alignment.Start, body)
                    Timestamp(t("Woke up", "醒来时间"), formatter.format(data.wokeUp), Alignment.End, body)
                }
                Spacer(Modifier.height(12.dp))
                Metric(t("Heart rate", "心率"), data.heartRate, t("Average", "平均"), medium)
                Metric(t("Respiratory rate", "呼吸频率"), data.respiratoryRate, t("Average", "平均"), medium)
            }
        }
        Spacer(Modifier.height(20.dp))
        Primary(t("See you tonight", "今晚见"), "closeReport", true, close)
        Spacer(Modifier.height((50.dp - bottomInset).coerceAtLeast(16.dp)))
    }
}

@Composable
private fun Timestamp(label: String, time: String, alignment: Alignment.Horizontal, body: FontFamily) {
    Column(horizontalAlignment = alignment) {
        Text(label, color = SecondaryInk, fontFamily = body, fontSize = 17.sp)
        Text(time, color = Ink, fontFamily = WheelMedium, fontSize = 18.sp)
    }
}

@Composable
private fun SleepTimeline(data: SleepData, awake: String, asleep: String, formatter: DateTimeFormatter) {
    val start = data.timeline.firstOrNull()?.start ?: return
    val end = data.timeline.lastOrNull()?.end ?: return
    val span = java.time.Duration.between(start, end).toMillis()
    if (span <= 0) return
    val segmentDescriptions = data.timeline.joinToString(". ") {
        "${formatter.format(it.start)}–${formatter.format(it.end)} · ${if (it.asleep) asleep else awake}"
    }
    Column(Modifier.semantics { contentDescription = segmentDescriptions },
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        listOf(false to awake, true to asleep).forEach { (sleeping, label) ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(label, Modifier.width(64.dp), fontSize = 11.sp, color = SecondaryInk)
                Canvas(Modifier.weight(1f).height(22.dp)) {
                    drawLine(Ink, Offset(0f, center.y), Offset(size.width, center.y), strokeWidth = 1.dp.toPx())
                    data.timeline.filter { it.asleep == sleeping }.forEach { segment ->
                        val x = (java.time.Duration.between(start, segment.start).toMillis().toFloat() / span).coerceIn(0f, 1f)
                        val endX = (java.time.Duration.between(start, segment.end).toMillis().toFloat() / span).coerceIn(x, 1f)
                        drawRoundRect(Ink, Offset(x * size.width, 0f), Size((endX - x) * size.width, size.height),
                            CornerRadius(4.dp.toPx()))
                    }
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(start = 64.dp), horizontalArrangement = Arrangement.SpaceBetween) {
            listOf(start, start.plusMillis(span / 2), end).forEach {
                Text(formatter.format(it), fontFamily = WheelRegular, fontSize = 11.sp, color = SecondaryInk)
            }
        }
    }
}

@Composable
private fun Metric(label: String, data: SleepMetric, average: String, medium: FontFamily) {
    HorizontalDivider(color = Ink)
    Spacer(Modifier.height(6.dp))
    Text(label, color = Ink, fontFamily = medium, fontSize = 18.sp)
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Bottom) {
        Text(String.format(Locale.ROOT, "%.1f", data.average).removeSuffix(".0"),
            Modifier.alignByBaseline(), color = Ink, fontFamily = WheelMedium, fontSize = 38.sp, lineHeight = 48.sp)
        Text(data.unit + " · " + average, Modifier.alignByBaseline(), color = SecondaryInk, fontSize = 17.sp)
    }
    Spacer(Modifier.height(10.dp))
}
