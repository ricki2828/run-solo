package app.runsolo.record

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import app.runsolo.MainActivity
import app.runsolo.R
import app.runsolo.core.live.LiveWords
import app.runsolo.core.live.PlaceWatch
import app.runsolo.core.model.Phase
import app.runsolo.core.model.RecorderState
import app.runsolo.core.record.CueWords

/**
 * The recording notification (plan §3): elapsed as a chronometer (no per-second notify),
 * a countdown chronometer for timed steps, LAP as the primary action (also on the lock
 * screen), Stop second. On 14+ the user can swipe it away; the in-app button remains.
 */
class RecorderNotification(private val context: Context) {
    private val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    fun createChannel() {
        val channel = NotificationChannel(CHANNEL_ID, "Recording", NotificationManager.IMPORTANCE_LOW).apply {
            description = "Shown while a run is being recorded"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
    }

    data class Content(
        val state: RecorderState,
        val phase: Phase,
        val repIndex: Int,
        val reps: Int?,
        /** elapsedRealtime at which the elapsed chronometer started (wall time of the run start, minus pauses). */
        val elapsedBaseRealtime: Long,
        /** Remaining ms of the current timed phase, or null for untimed phases. */
        val phaseRemainingMs: Long?,
        val lapIndex: Int,
        val hr: Int?,
        /** False in Free mode (plan §18.2): no LAP action at all, on the shade or the lock screen. */
        val lapAction: Boolean = true,
        /** Metres left in a distance step (the title shows them instead of a countdown). */
        val metresToGo: Double? = null,
        val cooper: Boolean = false,
        /**
         * "Mute tips" for this run (Phase 4 §3.5, LV1) while live compares are on. A notification
         * shows at most three actions, so it only fits beside Pause and Stop when there is no LAP.
         */
        val muteTipsAction: Boolean = false,
        /** The pause in force is the recorder's (the runner stopped), not the runner's. */
        val autoPaused: Boolean = false,
        /** A goal or the event: one stretch, so no LAP action and no "Rep 1/1". */
        val goal: Boolean = false,
        val place: PlaceWatch.State? = null,
        val paceSecPerKm: Double? = null,
        val avgSecPerKm: Double? = null,
    )

    fun build(c: Content): Notification {
        val title = title(c)
        val text = if (c.goal && c.phase == Phase.work) goalText(c) else buildString {
            if (c.lapAction) append("Lap ${c.lapIndex + 1}") else append("Free run")
            c.hr?.let { append("  ·  $it bpm") }
        }
        val b = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_runsupreme)
            .setColor(ARC)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            // Paused (the notification's Stop, or Pause): a tap opens the app on its finish screen.
            .setContentIntent(if (c.state == RecorderState.paused) finishInApp() else openApp())
        if (c.lapAction && !c.goal) b.addAction(0, "LAP", serviceAction(RecorderService.ACTION_LAP))
        b.addAction(0, if (c.state == RecorderState.paused) "Resume" else "Pause", serviceAction(if (c.state == RecorderState.paused) RecorderService.ACTION_RESUME else RecorderService.ACTION_PAUSE))
            .addAction(0, "Stop", serviceAction(RecorderService.ACTION_STOP))
        if (c.muteTipsAction && (!c.lapAction || c.goal)) b.addAction(0, "Mute tips", serviceAction(RecorderService.ACTION_MUTE_TIPS))
        if (c.state == RecorderState.paused) {
            b.setUsesChronometer(false)
        } else if (c.phaseRemainingMs != null) {
            // Count down to the phase boundary; the notification's clock is wall time.
            val endWall = System.currentTimeMillis() + c.phaseRemainingMs
            b.setUsesChronometer(true).setChronometerCountDown(true).setWhen(endWall).setShowWhen(true)
        } else {
            val startWall = System.currentTimeMillis() - (SystemClock.elapsedRealtime() - c.elapsedBaseRealtime)
            b.setUsesChronometer(true).setWhen(startWall).setShowWhen(true)
        }
        return b.build()
    }

    fun update(c: Content) = manager.notify(NOTIFICATION_ID, build(c))

    /** "Rep 3/8 · 212 m to go" for a distance step; "Rep 3/10 · work" (the countdown ticks beside it) for a time step. */
    internal fun title(c: Content): String {
        val rep = "Rep ${c.repIndex}${c.reps?.let { "/$it" } ?: ""}"
        val toGo = c.metresToGo?.let { " · ${it.toInt()} m to go" }
        return when {
            c.state == RecorderState.paused -> (if (c.autoPaused) "Auto-paused" else "Paused") + " · tap to finish"
            c.cooper && c.phase == Phase.work -> "12-minute test"
            c.goal && c.phase == Phase.work -> goalTitle(c)
            c.phase == Phase.work -> rep + (toGo ?: " · work")
            c.phase == Phase.recovery -> "Recover" + (toGo ?: " · $rep")
            c.phase == Phase.warmup -> if (c.cooper) "Warm up · start the test when ready" else "Warm up · start reps when ready"
            c.phase == Phase.cooldown -> "Cool down"
            else -> "Recording"
        }
    }

    /** "3rd · 20 s behind 2nd · 6:20 /km": place first, the live pace last; "5:20 /km" with no board to race. */
    private fun goalTitle(c: Content): String {
        val p = c.place
        val pace = c.paceSecPerKm?.let { "${CueWords.clock(it * 1_000)} /km" }
        fun s(ms: Long) = CueWords.clock(ms.toDouble()).takeIf { ms >= 60_000 } ?: "${(ms + 500) / 1_000} s"
        val place = p?.let {
            val up = it.upGapMs
            val down = it.downGapMs
            when {
                it.of <= 2 && up != null -> "${s(up)} behind ${it.lone ?: "your best"}"
                it.of <= 2 && down != null -> "${s(down)} ahead of ${it.lone ?: "your best"}"
                up != null -> "${LiveWords.ordinal(it.rank)} · ${s(up)} behind ${LiveWords.ordinal(it.rank - 1)}"
                down != null -> "1st · ${s(down)} clear of 2nd"
                else -> null
            }
        }
        return listOfNotNull(place, pace).joinToString(" · ").ifEmpty { "Recording" }
    }

    private fun goalText(c: Content): String = listOfNotNull(
        c.metresToGo?.let { if (it >= 1_000) "${(it / 100).toInt() / 10.0} km to go" else "${it.toInt()} m to go" },
        c.avgSecPerKm?.let { "avg ${CueWords.clock(it * 1_000)}" },
        c.hr?.let { "$it bpm" },
    ).joinToString("  ·  ")

    /** Momentary notification for a service start that has nothing to record. */
    fun buildIdle(): Notification = NotificationCompat.Builder(context, CHANNEL_ID)
        .setSmallIcon(R.drawable.ic_stat_runsupreme)
        .setColor(ARC)
        .setContentTitle("Run Supreme")
        .setSilent(true)
        .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        .build()

    private fun openApp(): PendingIntent {
        val i = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(context, 0, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /**
     * The paused notification's tap: the app on its finish screen (SAVE / RESUME / DISCARD, #89).
     * "Stop" itself is a broadcast that pauses at the tap, locked or not (an exact finish at the
     * line); Android 12 blocks opening an activity from that receiver, so the finish screen is
     * one tap on the notification away.
     */
    private fun finishInApp(): PendingIntent {
        val i = Intent(context, MainActivity::class.java).setAction(MainActivity.ACTION_FINISH).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(context, 1, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /** Broadcast to [RecorderActionReceiver]: reaches the running process, never starts the service. */
    private fun serviceAction(action: String): PendingIntent {
        val i = Intent(context, RecorderActionReceiver::class.java).setAction(action)
        return PendingIntent.getBroadcast(context, action.hashCode(), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    companion object {
        const val CHANNEL_ID = "recording"
        const val NOTIFICATION_ID = 1001
        /** Zone 1 blue (the Track Bend outer lane, `HrZones.distributionLight`) tints the small icon and actions. */
        const val ARC = 0xFF2F6DB5.toInt()
    }
}
