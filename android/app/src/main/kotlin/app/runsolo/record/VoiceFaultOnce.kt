package app.runsolo.record

/**
 * True for the first outcome of a session where the engine itself failed ([SpeechQueue.Outcome.engineFault]): the runner
 * is told once that beeps replaced the voice. Pure.
 */
class VoiceFaultOnce {
    private var raised = false

    fun shouldRaise(outcome: SpeechQueue.Outcome): Boolean {
        if (raised || !outcome.engineFault) return false
        raised = true
        return true
    }
}
