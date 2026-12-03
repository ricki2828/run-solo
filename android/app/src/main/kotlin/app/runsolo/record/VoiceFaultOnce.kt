package app.runsolo.record

/** True for the first `toned...` outcome of a session only: the runner is told once that beeps replaced the voice. Pure. */
class VoiceFaultOnce {
    private var raised = false

    fun shouldRaise(outcome: String): Boolean {
        if (raised || !outcome.startsWith("toned")) return false
        raised = true
        return true
    }
}
