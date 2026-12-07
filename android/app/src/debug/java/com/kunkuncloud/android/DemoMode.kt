package com.kunkuncloud.android

import android.content.Context

internal fun createDemoMode(context: () -> Context): ProductDemo {
    val preferences = context().getSharedPreferences("mock-sleep-settings", Context.MODE_PRIVATE)
    val clock = DemoClock()
    val controller = PlanController(
        PlanCodec.decode(preferences.getString("plan", null)), clock::read,
        { Access(true, true) },
        { preferences.edit().putString("plan", PlanCodec.encode(it)).commit() },
        { true }
    )
    return ProductDemo(controller, clock, MockDeviceService())
}
