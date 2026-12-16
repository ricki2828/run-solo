package app.runsolo.core.record

import app.runsolo.core.journal.JournalCodec
import app.runsolo.core.journal.JournalLine
import app.runsolo.core.journal.JournalReplay
import app.runsolo.core.model.CueProfile
import app.runsolo.core.model.LapSource
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.SessionSpec
import app.runsolo.core.model.Units
import app.runsolo.core.record.RecorderCore.LapDecision
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The Bronco test is a Laps run carrying a session with no steps: the runner's LAP taps end its 5 sets. */
class RecorderCoreBroncoTest {
    /** The Dart `SessionSpec.bronco`. */
    private val bronco = SessionSpec(
        templateId = "bronco", templateVersion = 1, name = "Bronco test", warmupSeconds = null, cooldownSeconds = null,
        lapLockout = false, cueProfile = CueProfile.standard, hrBand = null, steps = emptyList(),
    )

    @Test
    fun `a Laps run takes the bronco session and counts its 5 sets`() {
        assertEquals(emptyList(), bronco.problems())
        assertNull(RecorderCore.unsupported(RunMode.laps, bronco))
        val core = RecorderCore(RunMode.laps, bronco)
        core.start(0)
        for (set in 1..5) {
            core.tick(set * 45_000L, set * 240.0)
            assertEquals(LapDecision.accepted, core.lap(LapSource.button, set * 45_000L).first)
        }
        assertEquals(5, core.lapCount)
    }

    @Test
    fun `a killed bronco test restores from its journal`() {
        assertNull(RecorderCore.unsupported(RunMode.laps, bronco))
        val lines = listOf(
            JournalLine.Header(0, 1_000, "b", "d", "a", "UTC", RunMode.laps, bronco, Units.km),
            JournalLine.Sample(45_000, 46_000, 0.0, 0.0, null, 5.0, null, null),
            JournalLine.Lap(45_000, 46_000, LapSource.button),
        )
        val replay = JournalReplay.read(lines.joinToString("") { JournalCodec.encode(it) + "\n" }.encodeToByteArray())
        assertEquals(bronco, replay.header.session)
        val restored = RecorderCore.restore(replay, nowT = 9_000_000)
        assertEquals(1, restored.lapCount)
    }

    @Test
    fun `a bronco test never auto-pauses since its time is elapsed time`() {
        assertNull(RecorderCore.unsupported(RunMode.laps, bronco))
        val core = RecorderCore(RunMode.laps, bronco)
        core.start(0)
        assertFalse(core.autoPauseAllowed())
        assertFalse(core.autoPause(30_000))
        assertTrue(RecorderCore(RunMode.laps, null).autoPauseAllowed(), "a plain Laps run still does")
    }

    @Test
    fun `no other session may have no steps`() {
        val other = bronco.copy(templateId = "custom:x")
        assertTrue(other.problems().isNotEmpty())
        assertTrue(RecorderCore.unsupported(RunMode.laps, other) != null)
    }
}
