package app.runsolo.record

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import app.runsolo.core.live.CueComposer
import app.runsolo.core.live.CueSlot
import app.runsolo.core.live.LiveCoach
import app.runsolo.core.live.NudgeFollowUp
import app.runsolo.core.live.SpeechClock
import app.runsolo.core.live.TalkBudget
import app.runsolo.core.live.TalkLine
import app.runsolo.core.live.VoiceLevel
import app.runsolo.core.model.CueKind
import java.util.Locale

/**
 * Speaks the session cues (plan §3): TextToSpeech bound to the application context (it must
 * outlive the Activity — swiping the task away mid-run keeps the service alive), audio focus
 * held only while something is queued (a spoken line pauses playing music when the setting is on,
 * tones only duck it; either way it comes back after), a
 * tone fallback when TTS is missing or `speak` fails, and a short vibration on every cue so a
 * pocketed phone still registers. [enabled] mirrors `setCues`.
 */
/**
 * [now]: the session's clock for the 3 s stale rule; a replay passes its trace clock, so what is
 * dropped depends on trace time only, as in the JVM transcript fixture (T4).
 */
class CuePlayer(
    context: Context,
    /** False for a replay: [now] is trace time then, so what is judged against the real engine clock is left out ([dueNudge]). */
    private val wallClock: Boolean = true,
    private val now: () -> Long = { SystemClock.elapsedRealtime() },
) {
    private val context = context.applicationContext
    private val audio = this.context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    /** Holds lines asked for before the engine is ready, re-creates a dead engine, and logs every outcome ([SpeechQueue]). */
    private val queue = SpeechQueue()

    /** Bumped on every engine (re)build: a callback from an older engine is ignored. */
    private var engineGen = 0
    private var watching = false
    private var released = true
    private var tone: ToneGenerator? = null
    private var focus: AudioFocusRequest? = null

    /** The gain type [focus] was asked with. */
    private var focusGain = 0

    /** Music never stays paused for a line that does not end: a pause past its time drops to a duck. */
    private val pauseCap: Runnable = Runnable {
        synchronized(this) {
            if (focus != null && focusGain == AudioManager.AUDIOFOCUS_GAIN_TRANSIENT) duckInstead()
        }
    }

    private val speech = SpeechClock()
    private val followUp = NudgeFollowUp()

    /** The one arbiter of what is said (cadence v1): every spoken line below is offered to it first. */
    private val budget = TalkBudget()

    /** Settings → Voice → "Voice detail" for this run; set before start, read on the recorder thread. */
    var voiceLevel: VoiceLevel
        get() = synchronized(this) { budget.level }
        set(v) = synchronized(this) { budget.level = v }

    private var seq = 0

    /** The last [play] was dropped by the budget (not by cues being off): its compare was never said, so it is not journaled as fired. */
    private var dropped = false

    /** True once when the last [play] was dropped by the [TalkBudget]. */
    @Synchronized
    fun consumeDropped(): Boolean = dropped.also { dropped = false }

    /** Steep and zone 4+ right now: the km and half km lines stay quiet (set by the session each tick). */
    @Volatile
    var hardEffort: Boolean = false

    /** Utterances/tones in flight; focus is abandoned when it returns to zero. */
    private var inFlight = 0

    /** The quiet countdown beats among [inFlight] (not in the queue): a re-created engine never reports them done. */
    private val quiet = QuietBeats()
    var enabled: Boolean = true
        set(value) {
            synchronized(this) {
                field = value
                // Cues turned off in the silence between two beats: the rest of the km line is not said.
                if (!value) cancelBeats("muted")
            }
        }

    private var releaseWhenIdle = false

    /** When the start briefing is estimated to end (session clock); 0 = none in flight. A step boundary before it flushes it. */
    private var briefingEndsAt = 0L
    private var pendingQuiet: String? = null

    fun init() {
        synchronized(this) {
            released = false
            createEngine()
        }
        tone = try {
            ToneGenerator(AudioManager.STREAM_MUSIC, ToneGenerator.MAX_VOLUME)
        } catch (_: Exception) {
            null
        }
    }

    /** (Re)builds the TTS engine; the old one is shut down and its late callbacks ignored. Caller holds the lock. */
    private fun createEngine() {
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: Exception) {
        }
        tts = null
        ttsReady = false
        val gen = ++engineGen
        queue.engineStarting(mono())
        try {
            tts = TextToSpeech(context) { status ->
                main.post { onEngineInit(gen, status == TextToSpeech.SUCCESS) }
            }
        } catch (e: Exception) {
            Log.w(TAG, "tts init failed: $e")
            queue.note("-", "tts:init_failed ${e.javaClass.simpleName}")
            main.post { onEngineInit(gen, false) }
        }
    }

    @Synchronized
    private fun onEngineInit(gen: Int, ok: Boolean) {
        if (gen != engineGen) return
        val engine = tts
        var ready = ok && engine != null
        if (ready && engine != null) {
            try {
                engine.setLanguage(Locale.getDefault())
                // The same attributes as the focus request: spoken guidance, ducking music rather than pausing it.
                engine.setAudioAttributes(speechAttributes())
                engine.setOnUtteranceProgressListener(listenerFor(gen))
            } catch (e: Exception) {
                Log.w(TAG, "tts setup failed: $e")
                queue.note("-", "tts:setup_failed ${e.javaClass.simpleName}")
                ready = false
            }
        }
        ttsReady = ready
        Log.i(TAG, "tts ready=$ready (engine #$gen)")
        run(queue.engineInit(ready, mono()))
        pendingQuiet?.let {
            pendingQuiet = null
            if (ttsReady) speakIfReady(it)
        }
    }

    private fun listenerFor(gen: Int) = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String?) {
            main.post {
                synchronized(this@CuePlayer) {
                    if (gen == engineGen) {
                        SpeechQueue.parseUtteranceId(utteranceId)?.let { (id, attempt) ->
                            run(queue.utteranceStarted(id, attempt, mono()))
                            queue.speakingMs()?.let { capPause(it + PAUSE_MARGIN_MS) }
                        }
                    }
                }
            }
        }

        override fun onDone(utteranceId: String?) = finished(utteranceId, error = false)

        @Deprecated("Deprecated in Java")
        override fun onError(utteranceId: String?) = finished(utteranceId, error = true)

        override fun onError(utteranceId: String?, errorCode: Int) = finished(utteranceId, error = true)

        // Cut off by our own flush (a step boundary inside the briefing): finished, not a dead engine.
        override fun onStop(utteranceId: String?, interrupted: Boolean) = finished(utteranceId, error = false, stopped = true)

        private fun finished(utteranceId: String?, error: Boolean, stopped: Boolean = false) {
            main.post {
                synchronized(this@CuePlayer) {
                    if (gen != engineGen) return@synchronized
                    val parsed = SpeechQueue.parseUtteranceId(utteranceId)
                    if (parsed == null) {
                        // A quiet countdown beat ("q-..."): it only counts in flight.
                        if (quiet.done()) done()
                    } else {
                        val (id, attempt) = parsed
                        run(
                            when {
                                error -> queue.utteranceError(id, mono(), attempt)
                                stopped -> queue.utteranceStopped(id, mono(), attempt)
                                else -> queue.utteranceDone(id, mono(), attempt)
                            },
                        )
                    }
                }
            }
        }
    }

    private fun mono(): Long = SystemClock.elapsedRealtime()

    /** Runs what the queue decided: speak, beep, re-create the engine, or finish a line. Caller holds the lock. */
    private fun run(first: List<SpeechQueue.Action>) {
        val work = ArrayDeque(first)
        while (work.isNotEmpty()) {
            when (val a = work.removeFirst()) {
                is SpeechQueue.Action.Speak -> {
                    val engine = tts
                    // A line held for a starting engine was waiting under a duck: the pause starts now.
                    if (ttsReady) requestFocus(speech = true)
                    // Until it starts it gets the flat cap; a line already being said keeps its own.
                    if (queue.speakingMs() == null) capPause(PAUSE_CAP_MS)
                    val ok = ttsReady && engine != null && try {
                        engine.speak(a.item.text, TextToSpeech.QUEUE_ADD, fullVolume(), a.utteranceId) == TextToSpeech.SUCCESS
                    } catch (e: Exception) {
                        Log.w(TAG, "tts speak failed: $e")
                        queue.note(a.item.tag, "tts:speak_failed ${e.javaClass.simpleName}")
                        false
                    }
                    work.addAll(queue.speakResult(a.item, ok, mono()))
                }
                is SpeechQueue.Action.Tone -> {
                    // A step start keeps its own higher double beep, as before the queue.
                    tone?.startTone(if (a.item.accent) ToneGenerator.TONE_PROP_BEEP2 else ToneGenerator.TONE_PROP_BEEP, 250)
                    main.postDelayed({ done() }, 300)
                }
                SpeechQueue.Action.Recreate -> {
                    // The queue has already finished or re-queued its own lines (engineReplaced); the old engine's quiet
                    // beats will never call back either, so they stop counting in flight here.
                    Log.w(TAG, "re-creating the TTS engine (#${queue.recreateCount})")
                    queue.note("-", "tts:recreate #${queue.recreateCount}")
                    repeat(quiet.clear()) { done() }
                    // Music is not kept paused while a dead engine is rebuilt.
                    if (focus != null && focusGain == AudioManager.AUDIOFOCUS_GAIN_TRANSIENT) duckInstead()
                    // Those done() calls (or a Finish just before) can end the last line with releaseWhenIdle set: the
                    // player is released then, and a new engine would leak its TTS binding.
                    if (!released) createEngine()
                }
                is SpeechQueue.Action.Finish -> done()
                is SpeechQueue.Action.Gap -> {
                    // The silence between two beats is OUR timer, not an engine silent utterance (Samsung's engine is not
                    // trusted to honour one, nor to report it done): the line stays in flight, so focus is held across the
                    // gap and music neither resumes nor ducks again between beats. The pause cap must outlast the gap.
                    capPause(a.ms + PAUSE_MARGIN_MS)
                    val id = a.item.id
                    main.postDelayed({
                        synchronized(this) {
                            if (!released) if (enabled) run(queue.gapElapsed(id, mono())) else cancelBeats("muted")
                        }
                    }, a.ms)
                }
                SpeechQueue.Action.Silence -> try {
                    tts?.stop()
                } catch (e: Exception) {
                    Log.w(TAG, "tts stop failed: $e")
                    queue.note("-", "tts:stop_failed ${e.javaClass.simpleName}")
                }
            }
        }
    }

    /**
     * What happened to every line since the last call (`spoken`, `held:..`, `dropped:..`, `toned:..`, `cut:step`,
     * `cut:briefing_cut`, `cut:quiet_flush`, `cut:released`, `cut:engine_replaced`, `unconfirmed:held`,
     * `unconfirmed:sent`, `unconfirmed:speaking`), for the run journal.
     */
    @Synchronized
    fun drainOutcomes(): List<SpeechQueue.Outcome> = queue.drainLog()

    /** Logs lines the engine has not confirmed yet, for the journal's last read before it closes. */
    @Synchronized
    fun noteUnfinished() = queue.noteUnfinished()

    /** Ends what is left of a km line said in beats ([SpeechQueue.cancelBeats]); the clock forgets the beats that will not be said. */
    private fun cancelBeats(why: String) {
        val actions = queue.cancelBeats(why, mono())
        if (actions.isNotEmpty()) speech.interrupt(now())
        run(actions)
    }

    /** A line about to be queued cuts a km line out of its silence (or a step line cuts a beat): its unsaid beats leave the clock. */
    private fun forgetUnsaidBeats(t: Long, boundary: Boolean = false) {
        if (queue.isGapping() || (boundary && queue.chainActive())) speech.interrupt(t)
    }

    private fun capPause(ms: Long) {
        main.removeCallbacks(pauseCap)
        if (focus != null && focusGain == AudioManager.AUDIOFOCUS_GAIN_TRANSIENT) main.postDelayed(pauseCap, ms)
    }

    private fun duckInstead() {
        abandonFocus()
        requestFocus(speech = false)
    }

    /** Whether someone else's media is playing, for the journal: our own speech (navigation guidance) does not count. */
    private fun otherMediaPlaying(): Boolean = try {
        audio.activePlaybackConfigurations.any {
            val usage = it.audioAttributes.usage
            usage == AudioAttributes.USAGE_MEDIA || usage == AudioAttributes.USAGE_GAME || usage == AudioAttributes.USAGE_UNKNOWN
        }
    } catch (_: Exception) {
        false
    }

    /**
     * Logs what a silent run would need to know: the cue setting, the media stream, whether the beeper exists and where
     * the sound goes. Two notes, each short enough for a journal key.
     */
    @Synchronized
    fun noteAudioState() {
        val stream = try {
            "vol=${audio.getStreamVolume(AudioManager.STREAM_MUSIC)}/${audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)} " +
                "mute=${bit(audio.isStreamMute(AudioManager.STREAM_MUSIC))}"
        } catch (e: Exception) {
            "vol=?"
        }
        queue.note("-", "audio:cues=${bit(enabled)} $stream tone=${bit(tone != null)}")
        queue.note("-", "route:${outputRoute()}")
    }

    private fun bit(b: Boolean) = if (b) 1 else 0

    /** The device types speech goes to (Android 13+), else every connected output. */
    private fun outputRoute(): String = try {
        val devices = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            audio.getAudioDevicesForAttributes(speechAttributes()).map { it.type }
        } else {
            audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }
        }
        devices.distinct().joinToString(",") { deviceName(it) }.ifEmpty { "none" }
    } catch (e: Throwable) {
        "?"
    }

    private fun deviceName(type: Int) = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
        AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "earpiece"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "bt_a2dp"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "bt_sco"
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET -> "wired"
        AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE -> "usb"
        else -> "type$type"
    }

    private fun scheduleWatchdog() {
        if (watching) return
        watching = true
        main.postDelayed(watchdog, WATCHDOG_MS)
    }

    private val stepCheck: Runnable = Runnable {
        synchronized(this) {
            if (!released) run(queue.watchdog(mono()))
        }
    }

    private val watchdog = object : Runnable {
        override fun run() {
            synchronized(this@CuePlayer) {
                watching = false
                val expired = quiet.expire(mono())
                if (expired > 0) {
                    queue.note("quiet", "no_done")
                    repeat(expired) { done() }
                }
                if (tts == null && queue.heldCount == 0 && queue.inFlightCount == 0) return
                run(queue.watchdog(mono()))
                if (inFlight > 0 || queue.heldCount > 0 || queue.inFlightCount > 0) scheduleWatchdog()
            }
        }
    }

    @Synchronized
    fun release() {
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: Exception) {
        }
        tts = null
        released = true
        engineGen++
        ttsReady = false
        queue.clear()
        tone?.release()
        tone = null
        inFlight = 0
        quiet.clear()
        abandonFocus()
    }

    /**
     * One cue: a vibration, then [text] (from `CueWords`, JVM-tested) or, for `countdown`, three
     * tones a second apart. Called from the recorder thread; [done] from main.
     */
    @Synchronized
    fun play(kind: CueKind, text: String?) {
        play(kind, text, null)
    }

    /**
     * A cue with a live compare ([extra], Phase 4 §3.2) appended, within the 16-word budget; the
     * compare is dropped when the speech queued ahead would make it start more than 3 s late
     * ([SpeechClock]), the base cue is still said. [kind] null = a Free run's km split, with a
     * short vibration. A [nudge] (§3.5) is not appended: it follows as its own line once this cue
     * is done ([NudgeFollowUp], [dueNudge]). Any cue, countdown tones included, drops a follow-up
     * still waiting. Returns what was composed (null when nothing was said).
     *
     * A [tail] (the km check-in's extra metrics) is said in the same utterance after the compare, so
     * nothing can slip between them and it queues once. It sits outside the 16-word budget (the
     * check-in caps itself) and is dropped, like a compare, when the speech queued ahead would make
     * it start more than 3 s late; the base km line is still said then.
     */
    @Synchronized
    fun play(
        kind: CueKind?,
        text: String?,
        extra: String?,
        nudge: LiveCoach.Nudge? = null,
        tail: String? = null,
        slot: CueSlot = if (kind == null) CueSlot.km else CueSlot.structure,
        key: String? = null,
    ): CueComposer.Composed? {
        if (!enabled) {
            queue.note(key ?: kind?.name ?: slot.name, "voice_off")
            vibrate(kind ?: CueKind.minuteMark)
            return null
        }
        followUp.cancel()
        if (kind == CueKind.countdown) {
            vibrate(kind)
            cancelBeats("countdown")
            countdown()
            return null
        }
        val t = now()
        forgetUnsaidBeats(t, boundary = kind == CueKind.start || kind == CueKind.phaseEnd)
        val fresh = speech.freshAt(t)
        val composed = CueComposer.compose(text, extra?.takeIf { fresh })
        val head = composed.text
        if (head == null) {
            vibrate(kind ?: CueKind.minuteMark)
            return null
        }
        val full = if (tail != null && fresh) "${head.trimEnd()} $tail" else head
        // A km line is said in beats (distance/time/pace, the place, the extras) with a pause to digest between them.
        val beats = CueComposer.beats(composed, kind, slot, tail?.takeIf { fresh })
        // Interval and plan cues (a kind) are structure: they always speak. A km or half km line can be dropped or merged.
        val line = TalkLine(slot, key ?: "${slot.name}:${seq++}", full, whole = composed.compareSpoken, pauses = beats.size - 1)
        val offered = budget.offer(line, t, speech.busyUntil, hardEffort)
        if (offered == null) {
            dropped = true
            return null
        }
        // A step boundary (go, rep end) inside the start briefing cuts it off, so the cue is on time.
        if ((kind == CueKind.start || kind == CueKind.phaseEnd) && SpeechClock.interrupts(briefingEndsAt, t)) {
            briefingEndsAt = 0L
            flushSpeech(t)
        }
        vibrate(kind ?: CueKind.minuteMark)
        val words = offered.text
        // Merged with an event by the budget: its text is no longer the beats, so it is said whole.
        val said = if (offered.pauses > 0 && words == full) beats else listOf(words)
        speech.queued(t, said)
        say(kind, said.first(), line.key, boundary = kind == CueKind.start || kind == CueKind.phaseEnd, rest = said.drop(1))
        nudge?.let { followUp.offer(it, speech.busyUntil) }
        return if (words === head) composed else composed.copy(text = words)
    }

    /** A trail moment (climb ahead, ghost flip, final push, finish...): offered to the budget, said only when it passes. Null = dropped or held. */
    @Synchronized
    fun moment(line: TalkLine): TalkLine? {
        if (!enabled) return null
        val t = now()
        val out = budget.offer(line, t, speech.busyUntil, hardEffort) ?: return null
        sayMoment(out, t)
        return out
    }

    /** Once a tick: a held game beat whose gap has opened, said here; null when none is. The caller journals it. */
    @Synchronized
    fun dueMoment(): TalkLine? {
        if (!enabled) return null
        val t = now()
        val out = budget.poll(t, speech.busyUntil) ?: return null
        sayMoment(out, t)
        return out
    }

    private fun sayMoment(line: TalkLine, t: Long) {
        forgetUnsaidBeats(t)
        followUp.cancel()
        vibrate(CueKind.minuteMark)
        speech.queued(t, line.words)
        say(null, line.text, "moment:${line.key}")
    }

    /** When the speech queued so far will be done, on the session's clock (voice coaching only speaks when this has passed). */
    val speechBusyUntil: Long get() = synchronized(this) { speech.busyUntil }

    /** True while an utterance is queued or being said (the TTS has not reported done): a prompt's window waits for it. */
    val speaking: Boolean get() = synchronized(this) { inFlight > 0 }

    /**
     * Like [speechBusyUntil], and on the Coach level not before the budget's gap has opened: voice coaching keeps its own
     * cooldown, so it must not fire a line the budget would then drop.
     */
    val coachBusyUntil: Long
        get() = synchronized(this) {
            val busy = speech.busyUntil
            if (budget.level == VoiceLevel.coach) maxOf(busy, budget.gapOpensAt(now(), busy)) else busy
        }

    /** A nudge is waiting to follow its cue; coaching holds off so it is not dropped. */
    val nudgePending: Boolean get() = synchronized(this) { followUp.pending != null }

    /** A pause or Mute tips: a follow-up nudge still waiting is not said. */
    @Synchronized
    fun dropNudge() {
        followUp.cancel()
        // The same moments end a km line part way: its remaining beats describe a run that has stopped or is muted.
        cancelBeats("paused")
    }

    /** Once a tick: the follow-up nudge now due, said here; null when none is (or it was dropped). The caller journals it. */
    @Synchronized
    fun dueNudge(): LiveCoach.Nudge? {
        val t = now()
        // The nudge is estimated to follow its km line by the beat gap, but the engine may be slower than the estimate:
        // it waits (until its own window ends) for the line to be really over, and then for the same silence.
        if (wallClock) {
            val quiet = queue.quietForMs(mono())
            if (queue.chainActive() || quiet == null || quiet < CueComposer.BEAT_GAP_MS) return null
        }
        val n = followUp.due(t, speech.busyUntil) ?: return null
        if (!enabled) return null
        // A nudge is the tail of its km cue: it is counted against the budget but never gated by it.
        budget.record(TalkLine(CueSlot.paceStatus, "nudge:${n.rule}:${n.index}", n.text), t, speech.busyUntil)
        speech.queued(t, CueComposer.words(n.text))
        say(null, n.text, "nudge:${n.rule}")
        return n
    }

    /** The goal-reached line (§G): a long double buzz, then the words (spoken even over a queue: it is the moment). */
    @Synchronized
    fun goal(text: String) {
        vibrate(longArrayOf(0, 400, 150, 400))
        if (!enabled) return
        followUp.cancel()
        forgetUnsaidBeats(now())
        budget.record(TalkLine(CueSlot.finish, "goal:${seq++}", text), now(), speech.busyUntil)
        speech.queued(now(), CueComposer.words(text))
        say(CueKind.phaseEnd, text, "goal")
    }

    /** A buzz with no words of its own (a place gained or lost, PlaceWatch); silent when cues are off. */
    @Synchronized
    fun buzz(pattern: LongArray) {
        if (enabled) vibrate(pattern)
    }

    /**
     * A route alert (off route, back on route, a turn ahead): the buzz always (a pocketed phone, music playing), the
     * words only when cues are on. Never drops or delays a cue already queued: it is said in order like any line.
     */
    @Synchronized
    fun alert(text: String, pattern: LongArray, slot: CueSlot = CueSlot.turnaround) {
        vibrate(pattern)
        announce(text, slot)
    }

    /**
     * A spoken summary (start or end of a run, [SummaryWords][app.runsolo.core.record.SummaryWords]): no
     * vibration, and unlike [announce] it waits for TTS to finish starting instead of falling back to a
     * tone, because it is asked for right after [init]. [then] true releases the player once the line
     * is done (the end-of-run player has nothing else to say).
     */
    @Synchronized
    fun announceSummary(text: String, thenRelease: Boolean = false, briefing: Boolean = false) {
        if (!enabled) {
            if (thenRelease) release()
            return
        }
        releaseWhenIdle = thenRelease
        followUp.cancel()
        forgetUnsaidBeats(now())
        budget.record(TalkLine(CueSlot.structure, "summary:${seq++}", text), now(), speech.busyUntil)
        speech.queued(now(), CueComposer.words(text))
        if (briefing) briefingEndsAt = speech.busyUntil
        say(null, text, "summary")
        if (thenRelease) main.postDelayed({ release() }, RELEASE_SAFETY_MS)
    }

    /** Releases now when nothing is being said, else once the last line is done, and in any case within [IDLE_CAP_MS]. */
    @Synchronized
    fun releaseWhenIdle() {
        // A km line waiting out its silence belongs to a run that is over: not started again.
        cancelBeats("released")
        if (inFlight == 0) return release()
        releaseWhenIdle = true
        main.postDelayed({ release() }, IDLE_CAP_MS)
    }

    /**
     * Spoken without a vibration pattern of its own (e.g. "GPS weak"). [slot] says how much it matters: the default,
     * structure, always speaks; a coaching line (zone drift, pace status) can be dropped by the [TalkBudget].
     * Returns whether the line was handed to the speaker (false: dropped by the budget, or cues are off).
     */
    @Synchronized
    fun announce(text: String, slot: CueSlot = CueSlot.structure): Boolean {
        if (!enabled) return false
        val t = now()
        budget.offer(TalkLine(slot, "${slot.name}:${seq++}", text), t, speech.busyUntil, hardEffort) ?: return false
        forgetUnsaidBeats(t)
        followUp.cancel()
        speech.queued(t, CueComposer.words(text))
        say(null, text, "announce:${slot.name}")
        return true
    }

    /**
     * One short line for a screen with no recording (the Ready countdown): spoken only when TTS is
     * ready, interrupting any earlier beat, with no tone fallback and no vibration. Returns whether
     * it was handed to the engine; false means it was dropped and nothing sounded.
     */
    @Synchronized
    fun speakIfReady(text: String): Boolean {
        val engine = tts
        if (enabled && !ttsReady && engine != null) {
            // TTS is still starting: keep the line for up to 300 ms, then it is stale.
            pendingQuiet = text
            main.postDelayed({
                synchronized(this) {
                    if (pendingQuiet == text) {
                        pendingQuiet = null
                        queue.note("quiet", "dropped:stale")
                    }
                }
            }, QUIET_WAIT_MS)
            return false
        }
        if (!enabled) return false
        if (!ttsReady || engine == null) {
            queue.note("quiet", "dropped:no_engine")
            return false
        }
        requestFocus(speech = false)
        inFlight++
        quiet.add(mono())
        scheduleWatchdog()
        // QUEUE_FLUSH cuts any cue line the engine holds: each is ended (and logged as dropped) here, not left in flight.
        run(queue.flushed("quiet_flush", dropHeld = false))
        val spoke = try {
            engine.speak(text, TextToSpeech.QUEUE_FLUSH, fullVolume(), "q-${System.nanoTime()}") == TextToSpeech.SUCCESS
        } catch (_: Exception) {
            false
        }
        if (!spoke) {
            queue.note("quiet", "dropped:speak_refused")
            if (quiet.done()) done()
        } else {
            queue.note("quiet", "spoken")
        }
        return spoke
    }

    /** Stops what is being said and forgets what was queued behind it; the next line starts now. */
    private fun flushSpeech(t: Long) {
        try {
            tts?.stop()
        } catch (_: Exception) {
        }
        // What the engine was saying or held is gone: ended (and logged as dropped) now, so the late onStop finds nothing.
        run(queue.flushed("briefing_cut", dropHeld = true))
        speech.interrupt(t)
    }

    private fun countdown() {
        requestFocus(speech = false)
        for (i in 0..2) {
            inFlight++
            main.postDelayed({
                synchronized(this) { tone?.startTone(if (i == 2) ToneGenerator.TONE_PROP_BEEP2 else ToneGenerator.TONE_PROP_BEEP, 200) }
                main.postDelayed({ done() }, 250)
            }, i * 1_000L)
        }
    }

    private fun say(kind: CueKind?, text: String, tag: String, boundary: Boolean = false, rest: List<String> = emptyList()) {
        // Read before the focus request, which is what stops the music.
        val music = otherMediaPlaying()
        // A step line's age counts from here, not from after the hold for the countdown's "Go".
        val askedAt = mono()
        queue.note(tag, "line:m=${bit(music)} out=${outputRoute()}".take(LINE_NOTE_MAX))
        inFlight++
        scheduleWatchdog()
        // The Ready countdown's "Go" is still being said by its own engine: wait it out.
        val wait = holdSpeechUntil - SystemClock.elapsedRealtime()
        val accent = kind == CueKind.start
        if (wait > 0) {
            main.postDelayed({ sayNow(text, tag, accent, boundary, askedAt, rest) }, wait)
        } else {
            sayNow(text, tag, accent, boundary, askedAt, rest)
        }
    }

    @Synchronized
    private fun sayNow(text: String, tag: String, accent: Boolean, boundary: Boolean, askedAt: Long, rest: List<String> = emptyList()) {
        // Released while it waited out the countdown's "Go": nothing left to say it with.
        if (released) {
            queue.note(tag, "dropped:released")
            return done()
        }
        // Asked for only now, so the countdown's "Go" is not paused over while this line waits for it.
        requestFocus(speech = ttsReady)
        run(queue.submit(text, tag, mono(), accent = accent, boundary = boundary, askedAt = askedAt, beats = rest, gapMs = if (rest.isEmpty()) 0L else CueComposer.BEAT_GAP_MS))
        // The 2 s watchdog alone could leave a step line's beep late: look again just as it goes stale.
        if (boundary) main.postDelayed(stepCheck, STEP_CHECK_MS)
    }

    @Synchronized
    private fun done() {
        if (inFlight > 0) inFlight--
        if (inFlight == 0) {
            abandonFocus()
            if (releaseWhenIdle) release()
        }
    }

    private fun vibrate(kind: CueKind) = vibrate(
        when (kind) {
            CueKind.start, CueKind.phaseEnd -> longArrayOf(0, 120, 80, 120)
            CueKind.stop -> longArrayOf(0, 300)
            else -> longArrayOf(0, 80)
        },
    )

    private fun vibrate(pattern: LongArray) {
        try {
            val v = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            v.vibrate(VibrationEffect.createWaveform(pattern, -1))
        } catch (_: Exception) {
        }
    }

    private fun musicActive(): Boolean = try {
        audio.isMusicActive
    } catch (_: Exception) {
        false
    }

    private fun pauseMusicSetting(): Boolean =
        context.getSharedPreferences(RecorderService.PREFS, Context.MODE_PRIVATE).getBoolean(RecorderService.PREF_PAUSE_MUSIC, true)

    private fun fullVolume() = Bundle().apply { putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 1.0f) }

    /**
     * A pause (`TRANSIENT`) for a spoken line over playing music with the setting on, else a duck. Focus is held across
     * queued lines, so it is asked for again when a line needs the pause a duck did not give; a pause already held is
     * kept until everything is done (our own pause is why no music is playing then).
     */
    private fun requestFocus(speech: Boolean) {
        val pause = AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
        val held = if (focus != null) focusGain else null
        val gain = if (held == pause || (speech && pauseMusicSetting() && musicActive())) {
            pause
        } else {
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
        }
        if (held == gain) return
        abandonFocus()
        main.removeCallbacks(pauseCap)
        focusGain = gain
        val req = AudioFocusRequest.Builder(gain)
            .setAudioAttributes(speechAttributes())
            .setWillPauseWhenDucked(false)
            .build()
        focus = req
        // A denied request is journaled, but the line is still spoken: ducking is a courtesy, not a gate.
        val granted = try {
            audio.requestAudioFocus(req)
        } catch (_: Exception) {
            AudioManager.AUDIOFOCUS_REQUEST_FAILED
        }
        // Delayed focus is not asked for, so anything but granted is a refusal.
        if (granted != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) queue.note("-", "focus_denied")
        if (gain == pause) capPause(PAUSE_CAP_MS)
    }

    private fun speechAttributes(): AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private fun abandonFocus() {
        main.removeCallbacks(pauseCap)
        focus?.let { audio.abandonAudioFocusRequest(it) }
        focus = null
    }

    companion object {
        private const val TAG = "RunSolo/cues"

        /** The per-line note is cut here so its tag still fits the journal's 80-character key. */
        private const val LINE_NOTE_MAX = 56

        /** The longest a pause is held for a line that has not started, and the slack past a started line's length. */
        private const val PAUSE_CAP_MS = 8_000L
        private const val PAUSE_MARGIN_MS = 3_000L

        /** Just past the queue's 3 s step-line age. */
        private const val STEP_CHECK_MS = 3_100L

        /** How long a Ready countdown beat waits for TTS to finish starting. */
        private const val QUIET_WAIT_MS = 300L

        /** How long a run's own speech waits after the countdown's "Go" (its engine is separate; completion is not observable here). */
        const val GO_HOLD_MS = 1_200L

        /** [SystemClock.elapsedRealtime] before which a run's cues are held back; 0 = no hold. */
        @Volatile
        var holdSpeechUntil = 0L

        /** A one-shot player is released this long after its line was asked for, whatever TTS did. */
        /** The longest a finished run's last cue may keep the player alive. */
        private const val IDLE_CAP_MS = 2_000L

        private const val RELEASE_SAFETY_MS = 30_000L

        /** How often a held or in-flight line is checked for a frozen engine. */
        private const val WATCHDOG_MS = 2_000L
    }
}
