package com.kunkuncloud.android

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import java.time.LocalTime
import java.util.Locale
import kotlin.math.abs

@Composable
internal fun TimeWheel(value: LocalTime, zh: Boolean, ready: (Boolean) -> Unit = {},
                       change: (TimeField, Int) -> Unit) {
    var hourSettled by remember { mutableStateOf(false) }
    var minuteSettled by remember { mutableStateOf(false) }
    Row(Modifier.widthIn(max = 337.dp).fillMaxWidth().height(174.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        WheelColumn(value.hour, 24, if (zh) "小时" else "Hours", "wheelHours", Alignment.CenterEnd, Modifier.weight(1f), { settled ->
                hourSettled = settled
                ready(hourSettled && minuteSettled)
            }) {
            change(TimeField.Hour, it)
        }
        Text(":", fontFamily = WheelMedium, color = Ink, fontSize = 38.sp)
        WheelColumn(value.minute, 60, if (zh) "分钟" else "Minutes", "wheelMinutes", Alignment.CenterStart, Modifier.weight(1f), { settled ->
                minuteSettled = settled
                ready(hourSettled && minuteSettled)
            }) {
            change(TimeField.Minute, it)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun WheelColumn(value: Int, size: Int, label: String, tag: String, alignment: Alignment,
                        modifier: Modifier, ready: (Boolean) -> Unit, changed: (Int) -> Unit) {
    val middle = 500 * size
    val list = rememberLazyListState(middle + value)
    val onChanged by rememberUpdatedState(changed)
    val onReady by rememberUpdatedState(ready)
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    fun display(index: Int) = String.format(Locale.ROOT, "%02d", Math.floorMod(index, size))
    val selected by remember {
        derivedStateOf {
            val layout = list.layoutInfo
            val center = (layout.viewportEndOffset + layout.viewportStartOffset) / 2
            layout.visibleItemsInfo.minByOrNull { abs(it.offset + it.size / 2 - center) }?.index
        }
    }
    LaunchedEffect(list) {
        var last = value
        snapshotFlow { selected to list.isScrollInProgress }.collect { (index, scrolling) ->
            if (index == null) return@collect
            val option = index % size
            if (option != last) {
                last = option
                onChanged(option)
                haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
            }
            if (!scrolling && abs(index - middle) > size * 4) list.scrollToItem(middle + option)
            onReady(!scrolling)
        }
    }
    LazyColumn(
        modifier = modifier.fillMaxHeight().testTag(tag).semantics(mergeDescendants = true) {
            contentDescription = label
            stateDescription = display(value)
            customActions = listOf(
                CustomAccessibilityAction(if (label == "小时" || label == "分钟") "增加" else "Increase") {
                    scope.launch { list.scrollToItem((selected ?: middle) + 1) }
                    true
                },
                CustomAccessibilityAction(if (label == "小时" || label == "分钟") "减少" else "Decrease") {
                    scope.launch { list.scrollToItem((selected ?: middle) - 1) }
                    true
                }
            )
        },
        state = list, flingBehavior = rememberSnapFlingBehavior(list),
        contentPadding = PaddingValues(vertical = 52.dp)
    ) {
        items(size * 1001) { index ->
            val emphasis by remember(index) {
                derivedStateOf {
                    val layout = list.layoutInfo
                    val row = layout.visibleItemsInfo.firstOrNull { it.index == index }
                    if (row == null || row.size == 0) return@derivedStateOf 0f
                    val center = (layout.viewportEndOffset + layout.viewportStartOffset) / 2f
                    (1f - abs(row.offset + row.size / 2f - center) / row.size).coerceIn(0f, 1f)
                }
            }
            Box(Modifier.fillMaxWidth().height(70.dp), contentAlignment = alignment) {
                Text(display(index), fontFamily = if (emphasis > .5f) WheelMedium else WheelRegular,
                    color = lerp(WheelAdjacent, Ink, emphasis), fontSize = (24 + 14 * emphasis).sp)
            }
        }
    }
}
