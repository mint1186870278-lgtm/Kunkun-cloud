package com.kunkuncloud.android

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.graphics.Bitmap
import android.graphics.Canvas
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
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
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
private val titleEnglish = FontFamily(Font(R.font.english_title))
private val titleChinese = FontFamily(Font(R.font.chinese_title))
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
        bodyLarge = type.bodyLarge.copy(fontFamily = bodyFont),
        bodyMedium = type.bodyMedium.copy(fontFamily = bodyFont),
        labelLarge = type.labelLarge.copy(fontFamily = bodyFont)
    )) {
        Column(Modifier.fillMaxSize().background(Paper).safeDrawingPadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(if (state.mock) t("Mock demo", "模拟演示") else "", Modifier.weight(1f), color = Ink)
                Box {
                    TextButton(onClick = { menu = true }, modifier = Modifier.testTag("productControls")) {
                        Text(t("Options", "选项"))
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
            val issue = state.error ?: state.system.failure
            if (issue != null && issue != PlanResult.Success) {
                val message = when (issue) {
                    PlanResult.InvalidSchedule -> t("Choose a sleep window at least 15 minutes long.", "作息间隔至少为 15 分钟。")
                    PlanResult.PermissionUnavailable -> t("Bedtime intervention is paused. Check permissions.", "催睡已暂停，请检查权限。")
                    PlanResult.StorageFailed -> t("Could not save the change. For a safe stop, disable Kunkun in Accessibility settings.", "无法保存变更。如需停用，请在无障碍设置中关闭困困云。")
                    PlanResult.SchedulingFailed -> t("Could not schedule the next boundary. Intervention is paused.", "无法安排下次作息事件，催睡已暂停。")
                    PlanResult.Success -> ""
                }
                Text(message, Modifier.padding(horizontal = 28.dp, vertical = 4.dp), color = MaterialTheme.colorScheme.error)
            }
            key(state.page) {
                when (state.page) {
                    Page.Welcome -> Hero(state, "welcome", t("A little better\nsleep.", "今晚，\n睡个好觉。"),
                        t("Your little bedtime companion.", "你的睡前小伙伴。"), t("Get started", "开始"),
                        "start", { model.navigate(Page.Connect) }, wordmark = true)
                    Page.Connect -> Hero(state, "connection-ready", t("Connect Kunkun", "连接困困云"),
                        if (state.hasDevice) null else t("Mock device is available.", "可连接模拟设备。"),
                        if (state.hasDevice) t("Connect", "连接") else t("Connect Mock device", "连接模拟设备"),
                        "connectDevice", { if (state.hasDevice) model.connect() else model.enterMock() }, secondary = t("Set up bedtime without a device", "先设定作息") to model::nextSetup)
                    Page.Searching -> Hero(state, "connection-finding", t("Finding Kunkun...", "正在寻找困困云…"),
                        null, t("Searching...", "搜索中…"), "searching", {}, enabled = false)
                    Page.Connected -> Hero(state, "connection-done", t("We're connected!", "已连接"),
                        null, t("Continue", "继续"), "connectedContinue", model::nextSetup)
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
                    Page.Permissions -> Column(Modifier.padding(horizontal = 28.dp).verticalScroll(rememberScrollState()),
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
                        Hero(state, "reminder",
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
    }
}

@Composable
internal fun Heading(text: String, zh: Boolean) {
    Text(text, color = Ink, fontSize = 35.sp, lineHeight = 44.sp,
        fontFamily = if (zh) titleChinese else titleEnglish, textAlign = TextAlign.Center)
}

@Composable
private fun Hero(state: ProductState, art: String, title: String, subtitle: String?, button: String, tag: String,
                 action: () -> Unit, enabled: Boolean = true, outlined: Boolean = false, wordmark: Boolean = false,
                 secondary: Pair<String, () -> Unit>? = null, wheel: (@Composable () -> Unit)? = null) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val artHeight = (maxHeight * if (wheel == null) .36f else .28f).coerceIn(105.dp, 300.dp)
        Column(Modifier.fillMaxSize().padding(horizontal = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp, Alignment.CenterVertically)) {
                if (wordmark) Text("kunkun.", fontFamily = WheelMedium, fontSize = 25.sp)
                Art(art, Modifier.widthIn(max = 338.dp).fillMaxWidth().height(artHeight))
                Heading(title, state.chinese)
                subtitle?.let { Text(it, textAlign = TextAlign.Center, fontSize = 17.sp) }
                wheel?.invoke()
            }
            Primary(button, tag, enabled, action, outlined)
            secondary?.let { (label, callback) -> TextButton(onClick = callback) { Text(label) } }
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable
internal fun Primary(text: String, tag: String, enabled: Boolean, action: () -> Unit, outlined: Boolean = false) {
    val modifier = Modifier.widthIn(max = 464.dp).fillMaxWidth().heightIn(min = 56.dp).testTag(tag)
    if (outlined) OutlinedButton(onClick = action, enabled = enabled, modifier = modifier) {
        Text(text, fontSize = 17.sp, textAlign = TextAlign.Center)
    } else Button(onClick = action, enabled = enabled, modifier = modifier) {
        Text(text, fontSize = 17.sp, textAlign = TextAlign.Center)
    }
}

@Composable
internal fun Art(name: String, modifier: Modifier) {
    val assets = LocalContext.current.assets
    val bitmap = remember(name) {
        val picture = SVG.getFromAsset(assets, "art/$name.svg").renderToPicture()
        Bitmap.createBitmap(picture.width * 2, picture.height * 2, Bitmap.Config.ARGB_8888).apply {
            val canvas = Canvas(this)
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
    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).testTag("morningReport").padding(vertical = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Art("morning", Modifier.fillMaxWidth().height(200.dp))
            Heading(t("Good morning", "早上好"), state.chinese)
            if (report.source == DeviceSource.Mock) Text(t("Mock sleep data", "模拟睡眠数据"))
            Metric(t("Total sleep", "睡眠总时长"), "${data.seconds / 3600} h  ${data.seconds % 3600 / 60} min")
            Metric(t("Fell asleep · Woke up", "入睡 · 醒来"), "${formatter.format(data.fellAsleep)} · ${formatter.format(data.wokeUp)}")
            HorizontalDivider()
            Text(t("Sleep timeline", "睡眠时间轴"), fontSize = 20.sp)
            Row(Modifier.fillMaxWidth().height(10.dp)) {
                data.timeline.forEach { segment ->
                    val weight = java.time.Duration.between(segment.start, segment.end).seconds.coerceAtLeast(1)
                    Box(Modifier.weight(weight.toFloat()).fillMaxHeight().background(if (segment.asleep) Ink else WheelAdjacent))
                }
            }
            data.timeline.forEach { segment ->
                Text("${formatter.format(segment.start)}–${formatter.format(segment.end)} · " +
                    if (segment.asleep) t("Asleep", "睡眠") else t("Awake", "清醒"))
            }
            Metric(t("Heart rate", "心率"), "${data.heartRate.average.toInt()} ${data.heartRate.unit}")
            Metric(t("Respiratory rate", "呼吸频率"), "${data.respiratoryRate.average.toInt()} ${data.respiratoryRate.unit}")
        }
        Primary(t("See you tonight", "今晚见"), "closeReport", true, close)
        Spacer(Modifier.height(16.dp))
    }
}

@Composable
private fun Metric(label: String, value: String) {
    Surface(color = Color(0xFFF0F0ED), shape = RoundedCornerShape(18.dp), modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp)) {
            Text(label)
            Text(value, fontSize = 26.sp, fontFamily = WheelMedium)
        }
    }
}
