package app.runsolo.record

import android.content.Context
import app.runsolo.core.fs.JvmFileSystem
import app.runsolo.core.journal.JournalCodec
import app.runsolo.core.journal.JournalLine
import app.runsolo.core.journal.JournalReplay
import app.runsolo.core.model.LapSource
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.Units
import app.runsolo.core.run.RunPaths
import app.runsolo.platform.RecorderApiImpl
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** Lap times rebuilt from the journal after a kill, and treadmill calls with no run on. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class RestoredLapTimeTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val fs = JvmFileSystem(context.filesDir.toPath())
    private val w0 = 1_700_000_000_000L

    private fun restoredFirstLapMs(id: String, vararg lines: JournalLine): Long {
        fs.mkdirs(RunPaths.journalDir(id))
        val all = listOf(
            JournalLine.Header(0, w0, id, "d", "a", "UTC", RunMode.free, null, Units.km),
            JournalLine.Sample(1_000, w0 + 1_000, -33.8, 151.2, null, 5.0, 3.0, 150),
        ) + lines
        fs.openAppend(RunPaths.journal(id)).use { a -> for (l in all) a.write((JournalCodec.encode(l) + "\n").toByteArray()) }
        val session = RecordingSession(context, id, RunMode.free, null, Units.km, null, volumeKeyLaps = false)
        session.startResumed(JournalReplay.read(fs.readBytes(RunPaths.journal(id))))
        val active = session.status().laps.first().activeMs
        session.abortStart()
        return active
    }

    @Test
    fun `a kill while paused is taken off the lap once, not twice`() {
        // Paused at 60 s, killed for 30 s (a new device clock), resumed at 100 s, lap at 110 s: 70 s moving.
        val active = restoredFirstLapMs(
            "gap-paused",
            JournalLine.Pause(60_000, w0 + 60_000),
            JournalLine.Gap(0, w0 + 90_000, 30_000),
            JournalLine.Resume(10_000, w0 + 100_000),
            JournalLine.Lap(20_000, w0 + 110_000, LapSource.button),
        )
        assertEquals(70_000L, active)
    }

    @Test
    fun `a lap pressed in an auto-pause does not count the open pause`() {
        val active = restoredFirstLapMs(
            "lap-autopaused",
            JournalLine.AutoPause(60_000, w0 + 60_000),
            JournalLine.Lap(80_000, w0 + 80_000, LapSource.button),
        )
        assertEquals(60_000L, active)
    }

    @Test
    fun `treadmill calls with no run on do nothing instead of throwing`() {
        val api = RecorderApiImpl(context)
        val thrown = listOf(
            runCatching { api.setTreadmillDistance(100.0) },
            runCatching { api.addTreadmillMark(100.0) },
            runCatching { api.undoTreadmillMark() },
            runCatching { api.undoRepDone() },
        ).mapNotNull { it.exceptionOrNull()?.message }
        assertEquals(emptyList<String>(), thrown)
    }
}
