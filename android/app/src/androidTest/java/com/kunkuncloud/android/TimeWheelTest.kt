package com.kunkuncloud.android

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import java.time.LocalTime
import org.junit.Rule
import org.junit.Test

class TimeWheelTest {
    @get:Rule val compose = createComposeRule()

    @Test fun hourFlickDoesNotChangeMinutes() {
        val value = mutableStateOf(LocalTime.of(23, 17))
        compose.setContent { TimeWheel(value.value, false) { field, number -> value.value = field.merge(value.value, number) } }
        val hours = compose.onNodeWithTag("wheelHours")
        hours.performTouchInput { swipeUp() }
        hours.assert(!SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "23"))
        compose.onNodeWithTag("wheelMinutes").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "17"))
    }

    @Test fun accessibleStepsWrapBothIndependentFields() {
        val value = mutableStateOf(LocalTime.of(23, 59))
        compose.setContent { TimeWheel(value.value, false) { field, number -> value.value = field.merge(value.value, number) } }
        val hours = compose.onNodeWithTag("wheelHours")
        val minutes = compose.onNodeWithTag("wheelMinutes")
        val increaseHour = hours.fetchSemanticsNode().config[SemanticsActions.CustomActions].first().action
        compose.runOnIdle { increaseHour() }
        hours.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "00"))
        minutes.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "59"))
        val increaseMinute = minutes.fetchSemanticsNode().config[SemanticsActions.CustomActions].first().action
        compose.runOnIdle { increaseMinute() }
        hours.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "00"))
        minutes.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "00"))
    }

    @Test fun minuteFlickDoesNotChangeHours() {
        val value = mutableStateOf(LocalTime.of(7, 59))
        compose.setContent { TimeWheel(value.value, true) { field, number -> value.value = field.merge(value.value, number) } }
        val minutes = compose.onNodeWithTag("wheelMinutes")
        minutes.performTouchInput { swipeUp() }
        minutes.assert(!SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "59"))
        compose.onNodeWithTag("wheelHours").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "07"))
    }
}
