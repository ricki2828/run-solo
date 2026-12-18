package app.runsolo.record

/**
 * The pure state machine behind [CuePlayer]'s speech (no Android types, so it is JVM-tested). A cue asked for while the
 * TTS engine is still starting is HELD and spoken once it is ready, never turned into a beep and lost; an engine that
 * fails to start, whose `speak` is refused, errors before it said a word, or never starts an utterance (a frozen engine
 * process) is re-created, with the unsaid lines put back at the front in their order. Lines older than [maxAgeMs]
 * ([boundaryMaxAgeMs] for a step boundary) are not said late: they are toned, or dropped when they have no tone. Every
 * line ends as one final outcome in [drainLog] (`spoken`, `cut:<why>`, `dropped:<why>`, `toned:<why>`; `held` on the
 * way), which the session journals so a silent run can be diagnosed afterwards. `spoken` is therefore logged when the
 * line ends, not when it starts: a line cut part way is `cut:<why>` instead.
 *
 * Every line the player counts in flight ends in exactly one [Action.Finish] or [Action.Tone], also across a re-create
 * (started lines are finished, unstarted ones re-queued), so the player's focus is always abandoned.
 *
 * Callers pass a monotonic [now] in ms and run the returned [Action]s; results are fed back through [speakResult],
 * [utteranceStarted], [utteranceDone], [utteranceError] and [engineInit].
 */
class SpeechQueue(
    private val maxAgeMs: Long = 45_000L,
    private val maxHeld: Int = 8,
    private val startTimeoutMs: Long = 6_000L,
    private val initTimeoutMs: Long = 10_000L,
    private val maxRecreates: Int = 6,
    private val recreateGapMs: Long = 3_000L,
    private val maxAttempts: Int = 3,
    private val minDoneCapMs: Long = 30_000L,
    private val boundaryMaxAgeMs: Long = 3_000L,
) {
    enum class Engine { starting, ready, failed }

    /**
     * [accent]: the tone fallback is the higher double beep (a step start), not the plain one. [boundary]: a step starts
     * or ends with this line, so it is only worth saying on time.
     */
    class Item(
        val id: Long,
        text: String,
        val tag: String,
        tone: Boolean,
        queuedAt: Long,
        val accent: Boolean = false,
        val boundary: Boolean = false,
        /** The silence between this line's beats (see [rest]). */
        val gapMs: Long = 0L,
    ) {
        /** The beat being said now: a line of several beats ([rest]) is said one beat at a time. */
        var text: String = text
            private set
        var tone: Boolean = tone
            private set
        var queuedAt: Long = queuedAt
            private set

        /** The beats still to say after the current one, [gapMs] apart. Empty for an ordinary line. */
        val rest = ArrayDeque<String>()

        /** Attempts is never reset (a beat's utterance id stays unique); the retry budget counts from here. */
        var beatAttemptBase = 0

        /** 0 = the line's first beat; a later beat is only worth saying as part of the line (not after a pause or mute). */
        var beatIndex = 0

        fun nextBeat(now: Long, attemptsSoFar: Int) {
            beatIndex++
            text = rest.removeFirst()
            tone = false // a beep for the middle of a km line would say nothing
            queuedAt = now
            beatAttemptBase = attemptsSoFar
        }

        var attempts = 0
        var speakAt = 0L
        var started = false

        /** When the engine started saying it (monotonic ms), for [watchdog]'s stuck-line cap. */
        var startedAt = 0L

        /**
         * Its outcome was already logged at run stop, while it was still being said. Nothing may drain the log after
         * stop's drain (`journalVoice` in `RecordingSession.stop`): a later `spoken` would be a second outcome.
         */
        var closed = false
    }

    sealed class Action {
        /** Hand [item] to the engine (`QUEUE_ADD`, utterance id [utteranceId]); report back with [speakResult]. */
        data class Speak(val item: Item) : Action() {
            /** One id per attempt, so a late callback from an earlier attempt is told apart ([parseUtteranceId]). */
            val utteranceId: String = utteranceId(item.id, item.attempts)
        }

        /** Nothing can say [item]: a beep instead (the caller ends it with [toneDone] semantics itself). */
        data class Tone(val item: Item) : Action()

        /** Shut the engine down and build a new one; report back with [engineInit]. */
        object Recreate : Action()

        /** Stop what the engine is saying and has queued: a line it started too late is not to be heard. */
        object Silence : Action()

        /** [item] is finished without a tone (said, or dropped): the player's in-flight count goes down. */
        data class Finish(val item: Item) : Action()

        /**
         * A beat of [item] is said and more follow: the player waits [ms] (the line stays in flight, so music is not
         * released between beats) and then calls [gapElapsed].
         */
        data class Gap(val item: Item, val ms: Long) : Action()
    }

    /** [engineFault]: a line was toned because the engine itself was not usable, not just because it was late. */
    data class Outcome(val tag: String, val outcome: String, val engineFault: Boolean = false)

    var engine = Engine.starting
        private set
    private var engineSince = 0L
    private var recreates = 0
    private var lastRecreateAt = Long.MIN_VALUE / 2

    /** When the engine last finished a line: the next queued line can only start after it. */
    private var lastDoneAt = Long.MIN_VALUE / 2
    private var nextId = 1L
    private val held = ArrayDeque<Item>()
    private val flight = LinkedHashMap<Long, Item>()

    /** The line waiting out the silence between two of its beats (not in [flight]: the engine has nothing of it). */
    private var gapping: Item? = null
    private var gapStartedAt = 0L
    private val log = ArrayList<Outcome>()

    val heldCount: Int get() = held.size
    val inFlightCount: Int get() = flight.size

    /** Re-creates in the current failure streak (back to 0 once an engine starts). */
    val recreateCount: Int get() = recreates

    /** Outcomes since the last call, oldest first. */
    fun drainLog(): List<Outcome> = ArrayList(log).also { log.clear() }

    /** The engine is being (re)built now. */
    fun engineStarting(now: Long) {
        engine = Engine.starting
        engineSince = now
    }

    /** A line to say. [tag] names it in the log (the cue's slot/key); [askedAt] is when its age counts from. */
    fun submit(
        text: String,
        tag: String,
        now: Long,
        tone: Boolean = true,
        accent: Boolean = false,
        boundary: Boolean = false,
        askedAt: Long = now,
        beats: List<String> = emptyList(),
        gapMs: Long = 0L,
    ): List<Action> {
        // Another line is asked for in the middle of a km line's silence: it is not said around that line.
        val out = ArrayList<Action>(cancelGap("preempted"))
        // A step boundary (go, rep end) is on time: a km line being said in beats is cut, not waited for.
        if (boundary) cutChains("step", now, out)
        // Only a line with more beats to say is a chain: a plain line is never cut as one (cutChains), whatever gap is passed.
        val item = Item(nextId++, text, tag, tone, askedAt, accent, boundary, if (beats.isEmpty()) 0L else gapMs)
        item.rest.addAll(beats)
        if (stale(item, now)) {
            expire(item, out, engineFault = engine != Engine.ready)
            return out
        }
        when (engine) {
            Engine.ready -> out.addAll(speak(item, now))
            Engine.starting -> hold(item, now, "engine_starting", out)
            Engine.failed -> {
                hold(item, now, "engine_failed", out)
                if (!tryRecreate(now, out)) giveUp(now, out, "engine_failed")
            }
        }
        return out
    }

    /** The silence between two beats is over: the next beat is said (nothing when the line was cancelled meanwhile). */
    fun gapElapsed(id: Long, now: Long): List<Action> {
        val item = gapping?.takeIf { it.id == id } ?: return emptyList()
        gapping = null
        // The timer came back far too late (the looper was stalled): the point it makes is about a moment long gone.
        if (now - gapStartedAt >= item.gapMs + GAP_GRACE_MS) {
            item.rest.clear()
            if (!item.closed) note(item.tag, "cut:gap_late")
            return listOf(Action.Finish(item))
        }
        item.nextBeat(now, item.attempts)
        if (engine == Engine.ready) return speak(item, now)
        val out = ArrayList<Action>()
        hold(item, now, "engine_starting", out)
        return out
    }

    /**
     * The rest of the line being said in beats is not wanted ([why]: pause, mute): a line waiting in silence is ended
     * (`cut:`), a beat being said or queued is left to finish and its remaining beats are dropped (`trimmed:`).
     */
    fun cancelBeats(why: String, now: Long = 0L): List<Action> {
        val out = ArrayList<Action>(cancelGap(why))
        // A later beat already handed to the engine or held for it (refused, engine starting) has not been said: gone.
        cutChains(why, now, out, laterBeatsOnly = true)
        for (item in flight.values) trim(item, why)
        for (item in held) trim(item, why)
        return out
    }

    /**
     * Km lines said in beats are ended now ([why]): the engine is stopped, a beat being said is cut, and what the engine
     * held behind them is handed over again, in order (as [silence] does). [laterBeatsOnly]: only a second or later beat
     * that has not started (a first beat, or one being said, is left to finish: its remaining beats are trimmed).
     */
    private fun cutChains(why: String, now: Long, out: MutableList<Action>, laterBeatsOnly: Boolean = false) {
        val chain = flight.values.filter { it.gapMs > 0 && (!laterBeatsOnly || (it.beatIndex > 0 && !it.started)) }
        for (item in ArrayList(held)) if (item.gapMs > 0 && (!laterBeatsOnly || item.beatIndex > 0)) {
            held.remove(item)
            item.rest.clear()
            drop(item, why, out)
        }
        if (chain.isEmpty()) return
        out.add(Action.Silence)
        lastDoneAt = now
        for (item in chain) {
            flight.remove(item.id)
            item.rest.clear()
            if (item.started) cut(item, why, out) else drop(item, why, out)
        }
        for (item in ArrayList(flight.values)) {
            if (item.started) {
                flight.remove(item.id)
                cut(item, why, out)
            } else {
                out.addAll(speak(item, now))
            }
        }
    }

    /** A km line is waiting out the silence between two beats: any line asked for now cuts it. */
    fun isGapping(): Boolean = gapping != null

    /** A km line is being said in beats (a beat in the engine or held, or its silence): a nudge waits for it to end. */
    fun chainActive(): Boolean = gapping != null || flight.values.any { it.gapMs > 0 } || held.any { it.gapMs > 0 }

    /** How long nothing has been said or queued, or null while anything is: a nudge needs its own silence after a line. */
    fun quietForMs(now: Long): Long? = if (flight.isEmpty() && held.isEmpty() && gapping == null) now - lastDoneAt else null

    private fun trim(item: Item, why: String) {
        if (item.rest.isEmpty()) return
        item.rest.clear()
        note(item.tag, "trimmed:$why")
    }

    private fun cancelGap(why: String): List<Action> {
        val item = gapping ?: return emptyList()
        gapping = null
        item.rest.clear()
        if (!item.closed) note(item.tag, "cut:$why")
        return listOf(Action.Finish(item))
    }

    /** A beat of [item] is done: said whole (the line ends), or the silence before the next beat starts. */
    private fun beatDone(item: Item, now: Long): List<Action> {
        if (item.rest.isEmpty()) {
            if (!item.closed) note(item.tag, "spoken")
            return listOf(Action.Finish(item))
        }
        // Something else is queued behind it already: the rest of the km line would come after it, late.
        if (flight.isNotEmpty() || held.isNotEmpty()) {
            item.rest.clear()
            if (!item.closed) note(item.tag, "cut:preempted")
            return listOf(Action.Finish(item))
        }
        gapping = item
        gapStartedAt = now
        return listOf(Action.Gap(item, item.gapMs))
    }

    /**
     * The engine's init callback. On success the re-create budget starts over (it bounds one failure streak, not the
     * run; a line's own [maxAttempts] still bounds an engine that starts but never speaks). On failure the held lines
     * wait for the next re-create, then are toned.
     */
    fun engineInit(ok: Boolean, now: Long): List<Action> {
        val out = ArrayList<Action>()
        if (ok) {
            engine = Engine.ready
            engineSince = now
            recreates = 0
            note("-", "engine_ready")
            val queued = ArrayList(held)
            held.clear()
            for (item in queued) {
                // It waited for an engine that was not ready, too long.
                if (stale(item, now)) expire(item, out, engineFault = true) else out.addAll(speak(item, now))
            }
        } else {
            engine = Engine.failed
            engineSince = now
            note("-", "init_failed")
            if (!tryRecreate(now, out)) giveUp(now, out, "init_failed")
        }
        return out
    }

    /** `engine.speak` returned: anything but success means this engine is not usable. */
    fun speakResult(item: Item, ok: Boolean, now: Long): List<Action> {
        if (ok || flight[item.id] !== item) return emptyList()
        val out = ArrayList<Action>()
        note(item.tag, "speak_refused")
        fail(now, out, "speak_refused")
        return out
    }

    /**
     * The engine started saying a line. [attempt] = the attempt in its utterance id ([ANY] = the current one). A step
     * line that starts too late (it waited in the engine behind another) is silenced and toned instead.
     */
    fun utteranceStarted(id: Long, attempt: Int = ANY, now: Long = 0L): List<Action> {
        val item = flight[id]
        if (item != null) {
            if (!matches(item, attempt) || item.started) return emptyList()
            if (item.boundary && stale(item, now)) return silence(item, now)
            item.started = true
            item.startedAt = now
            return emptyList()
        }
        // A line re-queued after the watchdog gave up on it, which the old engine starts after all: it is being said now,
        // so it goes back in flight as started and is never said a second time.
        val late = held.firstOrNull { it.id == id && matches(it, attempt) } ?: return emptyList()
        held.remove(late)
        if (late.boundary && stale(late, now)) {
            val out = arrayListOf<Action>(Action.Silence)
            expire(late, out, engineFault = true)
            return out
        }
        late.started = true
        late.startedAt = now
        flight[late.id] = late
        return emptyList()
    }

    /** The engine stopped the utterance: before it started, it was never said. */
    fun utteranceStopped(id: Long, now: Long, attempt: Int = ANY): List<Action> {
        val item = flight[id]
        // A beat that had started and is stopped from outside was cut: the rest of its line is not said after it.
        if (item != null && item.started && matches(item, attempt)) item.rest.clear()
        if (item == null || item.started || !matches(item, attempt)) return utteranceDone(id, now, attempt)
        flight.remove(id)
        lastDoneAt = now
        val out = ArrayList<Action>()
        drop(item, "stopped", out)
        return out
    }

    fun utteranceDone(id: Long, now: Long = 0L, attempt: Int = ANY): List<Action> {
        val item = flight[id]
        if (item != null) {
            if (!matches(item, attempt)) return emptyList()
            flight.remove(id)
            // Done means the engine is free for the next line, whether or not its onStart arrived.
            lastDoneAt = now
            return beatDone(item, now)
        }
        // Done on the old engine while it waited, re-queued, for a new one: said (it was not marked started), finished once.
        val late = held.firstOrNull { it.id == id && matches(it, attempt) } ?: return emptyList()
        held.remove(late)
        lastDoneAt = now
        return beatDone(late, now)
    }

    /** The engine reported an error for the utterance (or stopped it before it started). */
    fun utteranceError(id: Long, now: Long, attempt: Int = ANY): List<Action> {
        val item = flight[id] ?: return emptyList()
        if (!matches(item, attempt)) return emptyList()
        val out = ArrayList<Action>()
        if (item.started) {
            flight.remove(id)
            lastDoneAt = now
            note(item.tag, "error_after_start")
            out.add(Action.Finish(item))
            return out
        }
        note(item.tag, "error_before_start")
        fail(now, out, "error_before_start")
        return out
    }

    /**
     * Called every few seconds while anything is in flight or held. Lines are queued with `QUEUE_ADD`, so a line waits
     * behind the one being said: only the OLDEST unstarted line is timed, and only when nothing is being said, from when
     * it could first have started (handed over, or the line before it done). Not started [startTimeoutMs] after that,
     * or an init that never called back, means a frozen engine: re-create it. A started line whose onDone never comes
     * (the TTS service died mid-line) is stuck after [doneCapMs]: it is finished here and the engine re-created.
     */
    fun watchdog(now: Long): List<Action> {
        val out = ArrayList<Action>()
        // A step line still waiting for an engine is not worth its words any more.
        for (item in held.filter { it.boundary && stale(it, now) }) {
            held.remove(item)
            expire(item, out, engineFault = true)
        }
        // A step line waiting in the engine behind another: toned on time, not after the line in front. A step line being
        // said is never cut for it (it is toned when its turn comes instead).
        if (flight.values.any { it.started } && flight.values.none { it.started && it.boundary }) {
            val waiting = flight.values.firstOrNull { !it.started && it.boundary && stale(it, now) }
            if (waiting != null) {
                out.addAll(silence(waiting, now))
                return out
            }
        }
        // The player's timer never came back: the line is ended, not left holding the focus.
        gapping?.let { if (now - gapStartedAt >= it.gapMs + GAP_GRACE_MS) out.addAll(cancelGap("gap_stuck")) }
        val stuck = flight.values.firstOrNull { it.started && now - it.startedAt >= doneCapMs(it) }
        if (stuck != null) {
            flight.remove(stuck.id)
            lastDoneAt = now
            note(stuck.tag, "no_done")
            out.add(Action.Finish(stuck))
            fail(now, out, "no_done")
            return out
        }
        val speaking = flight.values.any { it.started }
        val oldest = if (speaking) null else flight.values.firstOrNull { !it.started }
        if (oldest != null && now - maxOf(oldest.speakAt, lastDoneAt) >= startTimeoutMs) {
            note(oldest.tag, "no_start")
            fail(now, out, "no_start")
            return out
        }
        if (engine == Engine.starting && now - engineSince >= initTimeoutMs) {
            note("-", "init_timeout")
            engine = Engine.failed
            if (!tryRecreate(now, out)) giveUp(now, out, "init_timeout")
        } else if (engine == Engine.failed && held.isNotEmpty()) {
            if (!tryRecreate(now, out)) giveUp(now, out, "engine_failed")
        }
        return out
    }

    /**
     * The engine is shut down and replaced ([Action.Recreate] runs this itself first): its callbacks are ignored from
     * now on, so a line it was saying is finished here (the player abandons focus) and every line it had not started is
     * put back at the front, in order, to be said by the new engine.
     */
    fun engineReplaced(now: Long): List<Action> {
        val out = ArrayList<Action>()
        replaced(now, out)
        return out
    }

    /**
     * The engine's queue was flushed by the player ([why]: a step boundary cutting the briefing, or the Ready countdown's
     * `QUEUE_FLUSH`): a started line is finished, an unstarted one is dropped and logged. [dropHeld]: the lines still
     * waiting for the engine are forgotten too. The engine's late `onStop` then finds nothing.
     */
    fun flushed(why: String, dropHeld: Boolean): List<Action> {
        val out = ArrayList<Action>(cancelGap(why))
        val items = ArrayList(flight.values)
        flight.clear()
        for (item in items) if (item.started) cut(item, why, out) else drop(item, why, out)
        if (dropHeld) {
            val queued = ArrayList(held)
            held.clear()
            for (item in queued) drop(item, why, out)
        }
        return out
    }

    /** Held lines and anything in flight are forgotten (the player was released). */
    fun clear() {
        gapping?.let { if (!it.closed) note(it.tag, "cut:released") }
        gapping = null
        for (item in held) note(item.tag, "dropped:released")
        for (item in flight.values) if (!item.closed) note(item.tag, if (item.started) "cut:released" else "dropped:released")
        held.clear()
        flight.clear()
    }

    /** How long a started line may take before it counts as stuck: twice its spoken length, at least [minDoneCapMs]. */
    private fun doneCapMs(item: Item): Long = maxOf(minDoneCapMs, spokenMs(item) * 2)

    private fun spokenMs(item: Item): Long = item.text.split(' ').count { it.isNotBlank() } * MS_PER_WORD

    /** Words of the line being said at the pace the stuck-line cap uses, or null when none is. */
    fun speakingMs(): Long? = flight.values.firstOrNull { it.started }?.let { spokenMs(it) }

    /** The run is closing: lines still waiting, or handed to the engine with no call back yet, are logged as such. */
    fun noteUnfinished() {
        gapping?.let {
            note(it.tag, "unconfirmed:gap")
            it.closed = true // its outcome is logged: whatever happens to it later is not a second one
        }
        for (item in held) note(item.tag, "unconfirmed:held")
        for (item in flight.values) {
            note(item.tag, if (item.started) "unconfirmed:speaking" else "unconfirmed:sent")
            if (item.started) item.closed = true
        }
    }

    private fun stale(item: Item, now: Long) = now - item.queuedAt > if (item.boundary) boundaryMaxAgeMs else maxAgeMs

    private fun expire(item: Item, out: MutableList<Action>, engineFault: Boolean = false) {
        if (item.tone) toneIt(item, "stale", out, engineFault) else drop(item, "stale", out)
    }

    /** [late] is being started too late: the engine is stopped, and what it still had queued behind it is handed over again. */
    private fun silence(late: Item, now: Long): List<Action> {
        flight.remove(late.id)
        lastDoneAt = now
        val out = arrayListOf<Action>(Action.Silence)
        expire(late, out)
        for (item in ArrayList(flight.values)) {
            when {
                item.started -> {
                    flight.remove(item.id)
                    note(item.tag, "cut:step")
                    out.add(Action.Finish(item))
                }
                stale(item, now) -> {
                    flight.remove(item.id)
                    expire(item, out)
                }
                else -> out.addAll(speak(item, now))
            }
        }
        return out
    }

    private fun matches(item: Item, attempt: Int) = attempt == ANY || item.attempts == attempt

    private fun speak(item: Item, now: Long): List<Action> {
        item.attempts++
        item.speakAt = now
        item.started = false
        flight[item.id] = item
        return listOf(Action.Speak(item))
    }

    private fun hold(item: Item, now: Long, why: String): List<Action> {
        val out = ArrayList<Action>()
        hold(item, now, why, out)
        return out
    }

    private fun hold(item: Item, now: Long, why: String, out: MutableList<Action>) {
        while (held.size >= maxHeld) drop(held.removeFirst(), "overflow", out)
        held.addLast(item)
        note(item.tag, "held:$why")
    }

    /**
     * This engine is not usable: every line it has not started goes back to the front (in order, the failing one first),
     * then it is re-created, or, with the budget used up, what is held is toned. A started line stays in flight until
     * its callback or the re-create finishes it.
     */
    private fun fail(now: Long, out: MutableList<Action>, why: String) {
        engine = Engine.failed
        engineSince = now
        requeueUnstarted(now, out, why)
        if (!tryRecreate(now, out)) giveUp(now, out, why)
    }

    private fun replaced(now: Long, out: MutableList<Action>) {
        val started = flight.values.filter { it.started }
        for (item in started) {
            flight.remove(item.id)
            cut(item, "engine_replaced", out)
        }
        requeueUnstarted(now, out, "engine_replaced")
    }

    /** The unstarted lines in flight go back to the front of [held], keeping their order (attempts and age permitting). */
    private fun requeueUnstarted(now: Long, out: MutableList<Action>, why: String) {
        val unstarted = flight.values.filter { !it.started }
        val keep = ArrayList<Item>()
        for (item in unstarted) {
            flight.remove(item.id)
            when {
                stale(item, now) -> expire(item, out, engineFault = true)
                item.attempts - item.beatAttemptBase >= maxAttempts -> {
                    if (item.tone) toneIt(item, "retries_exhausted", out) else drop(item, "retries_exhausted", out)
                }
                else -> keep.add(item)
            }
        }
        if (keep.isNotEmpty()) held.addAll(0, keep)
        while (held.size > maxHeld) drop(held.removeFirst(), "overflow", out)
    }

    private fun tryRecreate(now: Long, out: MutableList<Action>): Boolean {
        if (engine == Engine.starting) return true
        if (recreates >= maxRecreates || now - lastRecreateAt < recreateGapMs) return recreates < maxRecreates
        recreates++
        lastRecreateAt = now
        replaced(now, out)
        engine = Engine.starting
        engineSince = now
        out.add(Action.Recreate)
        return true
    }

    /** The engine cannot be rebuilt (budget used up): what is held is toned (a beep says a cue happened) or dropped. */
    private fun giveUp(now: Long, out: MutableList<Action>, why: String) {
        if (recreates < maxRecreates) return
        val queued = ArrayList(held)
        held.clear()
        for (item in queued) if (item.tone) toneIt(item, why, out) else drop(item, why, out)
    }

    /** [item] was being said and is ended part way. */
    private fun cut(item: Item, why: String, out: MutableList<Action>) {
        note(item.tag, "cut:$why")
        out.add(Action.Finish(item))
    }

    private fun toneIt(item: Item, why: String, out: MutableList<Action>, engineFault: Boolean = true) {
        note(item.tag, "toned:$why", engineFault)
        out.add(Action.Tone(item))
    }

    private fun drop(item: Item, why: String, out: MutableList<Action>) {
        note(item.tag, "dropped:$why")
        out.add(Action.Finish(item))
    }

    /** Adds an outcome to the log (also used by the player for focus and engine events). */
    fun note(tag: String, outcome: String, engineFault: Boolean = false) {
        // Undrained (a Ready screen with no recording to journal it), the log keeps only the newest entries.
        if (log.size >= MAX_LOG) log.removeAt(0)
        log.add(Outcome(tag, outcome, engineFault))
    }

    companion object {
        /** Matches any attempt of a line (a callback whose id carries no attempt). */
        const val ANY = -1

        private const val MAX_LOG = 256

        /** How long past its gap a line may wait for the player's timer before it is ended. */
        private const val GAP_GRACE_MS = 5_000L

        /** A generous spoken pace (150 words a minute) for the stuck-line cap. */
        private const val MS_PER_WORD = 400L

        fun utteranceId(id: Long, attempt: Int): String = "cue-$id.$attempt"

        /** The queue's (id, attempt) of an utterance id, or null for one that is not a queued line (a quiet `q-` beat). */
        fun parseUtteranceId(utteranceId: String?): Pair<Long, Int>? {
            val body = utteranceId?.takeIf { it.startsWith("cue-") }?.substring(4) ?: return null
            val dot = body.indexOf('.')
            if (dot < 0) return body.toLongOrNull()?.let { it to ANY }
            val id = body.substring(0, dot).toLongOrNull() ?: return null
            val attempt = body.substring(dot + 1).toIntOrNull() ?: return null
            return id to attempt
        }
    }
}
