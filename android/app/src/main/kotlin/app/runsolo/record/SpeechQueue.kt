package app.runsolo.record

/**
 * The pure state machine behind [CuePlayer]'s speech (no Android types, so it is JVM-tested). A cue asked for while the
 * TTS engine is still starting is HELD and spoken once it is ready, never turned into a beep and lost; an engine that
 * fails to start, whose `speak` is refused, errors before it said a word, or never starts an utterance (a frozen engine
 * process) is re-created, with the unsaid lines put back at the front. Lines older than [maxAgeMs] are dropped, not
 * said late. Every line ends as exactly one outcome in [drainLog] (`spoken`, `held`, `dropped:<why>`, `toned:<why>`),
 * which the session journals so a silent run can be diagnosed afterwards.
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
) {
    enum class Engine { starting, ready, failed }

    class Item(val id: Long, val text: String, val tag: String, val tone: Boolean, val queuedAt: Long) {
        var attempts = 0
        var speakAt = 0L
        var started = false
    }

    sealed class Action {
        /** Hand [item] to the engine (`QUEUE_ADD`, utterance id [utteranceId]); report back with [speakResult]. */
        data class Speak(val item: Item) : Action() { val utteranceId: String get() = "cue-${item.id}" }

        /** Nothing can say [item]: a beep instead (the caller ends it with [toneDone] semantics itself). */
        data class Tone(val item: Item) : Action()

        /** Shut the engine down and build a new one; report back with [engineInit]. */
        object Recreate : Action()

        /** [item] is finished without a tone (said, or dropped): the player's in-flight count goes down. */
        data class Finish(val item: Item) : Action()
    }

    data class Outcome(val tag: String, val outcome: String)

    var engine = Engine.starting
        private set
    private var engineSince = 0L
    private var recreates = 0
    private var lastRecreateAt = Long.MIN_VALUE / 2
    private var nextId = 1L
    private val held = ArrayDeque<Item>()
    private val flight = LinkedHashMap<Long, Item>()
    private val log = ArrayList<Outcome>()

    val heldCount: Int get() = held.size
    val inFlightCount: Int get() = flight.size
    val recreateCount: Int get() = recreates

    /** Outcomes since the last call, oldest first. */
    fun drainLog(): List<Outcome> = ArrayList(log).also { log.clear() }

    /** The engine is being (re)built now. */
    fun engineStarting(now: Long) {
        engine = Engine.starting
        engineSince = now
    }

    /** A line to say. [tag] names it in the log (the cue's slot/key). */
    fun submit(text: String, tag: String, now: Long, tone: Boolean = true): List<Action> {
        val item = Item(nextId++, text, tag, tone, now)
        return when (engine) {
            Engine.ready -> speak(item, now)
            Engine.starting -> hold(item, now, "engine_starting")
            Engine.failed -> {
                val out = ArrayList<Action>()
                hold(item, now, "engine_failed", out)
                if (!tryRecreate(now, out)) giveUp(now, out, "engine_failed")
                out
            }
        }
    }

    /** The engine's init callback. On failure the held lines wait for the next re-create, then are toned. */
    fun engineInit(ok: Boolean, now: Long): List<Action> {
        val out = ArrayList<Action>()
        if (ok) {
            engine = Engine.ready
            engineSince = now
            val queued = ArrayList(held)
            held.clear()
            for (item in queued) {
                if (now - item.queuedAt > maxAgeMs) drop(item, "stale", out) else out.addAll(speak(item, now))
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
        if (ok) return emptyList()
        flight.remove(item.id)
        val out = ArrayList<Action>()
        note(item.tag, "speak_refused")
        engine = Engine.failed
        engineSince = now
        requeue(item, now, out, "speak_refused")
        if (!tryRecreate(now, out)) giveUp(now, out, "speak_refused")
        return out
    }

    fun utteranceStarted(id: Long) {
        val item = flight[id] ?: return
        if (!item.started) {
            item.started = true
            note(item.tag, "spoken")
        }
    }

    fun utteranceDone(id: Long): List<Action> {
        val item = flight.remove(id) ?: return emptyList()
        return listOf(Action.Finish(item))
    }

    /** The engine reported an error for the utterance (or stopped it before it started). */
    fun utteranceError(id: Long, now: Long): List<Action> {
        val item = flight.remove(id) ?: return emptyList()
        val out = ArrayList<Action>()
        if (item.started) {
            note(item.tag, "error_after_start")
            out.add(Action.Finish(item))
            return out
        }
        note(item.tag, "error_before_start")
        engine = Engine.failed
        engineSince = now
        requeue(item, now, out, "error_before_start")
        if (!tryRecreate(now, out)) giveUp(now, out, "error_before_start")
        return out
    }

    /**
     * Called every few seconds while anything is in flight or held: an utterance that has not started [startTimeoutMs]
     * after it was handed over, or an init that never called back, means a frozen engine: re-create it.
     */
    fun watchdog(now: Long): List<Action> {
        val out = ArrayList<Action>()
        val stuck = flight.values.filter { !it.started && now - it.speakAt >= startTimeoutMs }
        if (stuck.isNotEmpty()) {
            engine = Engine.failed
            engineSince = now
            for (item in stuck) {
                flight.remove(item.id)
                note(item.tag, "no_start")
                requeue(item, now, out, "no_start")
            }
            if (!tryRecreate(now, out)) giveUp(now, out, "no_start")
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

    /** Held lines and anything in flight are forgotten (the player was released). */
    fun clear() {
        held.clear()
        flight.clear()
    }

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

    /** An unsaid line goes back to the front of the queue, once its attempts are not used up. */
    private fun requeue(item: Item, now: Long, out: MutableList<Action>, why: String) {
        when {
            now - item.queuedAt > maxAgeMs -> drop(item, "stale", out)
            item.attempts >= maxAttempts -> {
                if (item.tone) toneIt(item, "retries_exhausted", out) else drop(item, "retries_exhausted", out)
            }
            else -> held.addFirst(item)
        }
    }

    private fun tryRecreate(now: Long, out: MutableList<Action>): Boolean {
        if (engine == Engine.starting) return true
        if (recreates >= maxRecreates || now - lastRecreateAt < recreateGapMs) return recreates < maxRecreates
        recreates++
        lastRecreateAt = now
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

    private fun toneIt(item: Item, why: String, out: MutableList<Action>) {
        note(item.tag, "toned:$why")
        out.add(Action.Tone(item))
    }

    private fun drop(item: Item, why: String, out: MutableList<Action>) {
        note(item.tag, "dropped:$why")
        out.add(Action.Finish(item))
    }

    /** Adds an outcome to the log (also used by the player for focus and engine events). */
    fun note(tag: String, outcome: String) {
        log.add(Outcome(tag, outcome))
    }
}
