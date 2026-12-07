package com.kunkuncloud.android

import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.sp
import androidx.compose.material3.DropdownMenuItem

@Composable
internal fun RowScope.DemoHeader(state: ProductState, color: Color) {
    if (state.mock) Text(state.text("Mock demo", "模拟演示"), Modifier.weight(1f), color = color)
    else Spacer(Modifier.weight(1f))
}

@Composable
internal fun DemoModeMenu(state: ProductState, model: ProductSession, select: (() -> Unit) -> Unit) {
    if (state.mock) {
        DropdownMenuItem(text = { Text(state.text("Exit Mock · Return to system", "退出模拟 · 返回系统模式")) },
            onClick = { select(model::exitMock) })
    } else if (state.demoAvailable) {
        DropdownMenuItem(text = { Text(state.text("Enter Mock demo", "进入模拟演示")) },
            onClick = { select(model::enterMock) })
    }
}

@Composable
internal fun DemoPlaybackMenu(state: ProductState, model: ProductSession, select: (() -> Unit) -> Unit) {
    if (state.mock && state.page == Page.Monitoring) {
        DropdownMenuItem(text = { Text(state.text("Advance to bedtime", "推进到睡觉时间")) },
            onClick = { select(model::previewBedtime) })
        DropdownMenuItem(text = { Text(state.text("Simulate disconnection", "模拟断线")) },
            onClick = { select(model::disconnectDevice) })
        DropdownMenuItem(text = { Text(state.text("Wake with report", "起床并显示晨报")) },
            onClick = { select { model.showReport() } })
        DropdownMenuItem(text = { Text(state.text("Wake without data", "起床但无数据")) },
            onClick = { select { model.showReport(withData = false) } })
    }
    if (model.isPreview && state.page == Page.Snoozed)
        DropdownMenuItem(text = { Text(state.text("Advance five minutes", "推进至五分钟到期")) },
            onClick = { select(model::previewExpiry) })
}

internal fun interventionStopLabel(state: ProductState): String =
    if (state.mock) state.text("Stop Mock intervention", "停用模拟催睡")
    else state.text("Stop bedtime intervention", "停用催睡限制")

internal fun demoUnlockAction(state: ProductState, model: ProductSession): Pair<String, () -> Unit>? =
    if (model.isPreview) state.text("5 more minutes", "再等五分钟") to model::previewUnlock else null

@Composable
internal fun DemoReportLabel(state: ProductState, report: SleepReport, color: Color, body: FontFamily) {
    if (report.source == DeviceSource.Mock) Text(state.text("Mock sleep data", "模拟睡眠数据"),
        color = color, fontFamily = body, fontSize = 12.sp)
}
