@file:Suppress("UNUSED_PARAMETER")

package com.kunkuncloud.android

import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily

@Composable
internal fun RowScope.DemoHeader(state: ProductState, color: Color) {
    Spacer(Modifier.weight(1f))
}

@Composable
internal fun DemoModeMenu(state: ProductState, model: ProductSession, select: (() -> Unit) -> Unit) = Unit

@Composable
internal fun DemoPlaybackMenu(state: ProductState, model: ProductSession, select: (() -> Unit) -> Unit) = Unit

internal fun interventionStopLabel(state: ProductState): String =
    state.text("Stop bedtime intervention", "停用催睡限制")

internal fun demoUnlockAction(state: ProductState, model: ProductSession): Pair<String, () -> Unit>? = null

@Composable
internal fun DemoReportLabel(state: ProductState, report: SleepReport, color: Color, body: FontFamily) = Unit
