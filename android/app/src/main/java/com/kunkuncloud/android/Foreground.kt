package com.kunkuncloud.android

enum class WindowEvidence { OrdinaryActivity, SafetySurface, Transient, Unknown }

// Transient events do not replace a confirmed application. Unknown windows fail open.
class ForegroundState {
    var ordinary: Boolean = false
        private set

    fun observe(evidence: WindowEvidence) {
        when (evidence) {
            WindowEvidence.OrdinaryActivity -> ordinary = true
            WindowEvidence.SafetySurface, WindowEvidence.Unknown -> ordinary = false
            WindowEvidence.Transient -> Unit
        }
    }

    fun reset() { ordinary = false }
}

fun classifyWindow(safetyPackage: Boolean, knownActivity: Boolean,
                   sameOrdinaryPackage: Boolean): WindowEvidence = when {
    safetyPackage -> WindowEvidence.SafetySurface
    knownActivity -> WindowEvidence.OrdinaryActivity
    sameOrdinaryPackage -> WindowEvidence.Transient
    else -> WindowEvidence.Unknown
}
