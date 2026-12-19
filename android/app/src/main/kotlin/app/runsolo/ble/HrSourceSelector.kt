package app.runsolo.ble

import app.runsolo.core.model.HrReading

/**
 * Chooses where the recorder's heart rate comes from while "Use Health Supreme for strap HR" is on:
 * Health Supreme's live bus (default) or the strap directly ([BleHrClient]). Pure logic, no Android.
 *
 * Rules (contract `live_hr_v1`, constants in [LiveHrContract]):
 *  - A fresh Health sample is used. No fresh sample for [fallbackAfterMs] since [start] / the last one:
 *    the strap client is started ([HrSink.startBle]) and the source becomes the strap.
 *  - While on the strap, Health is used again only after [switchBackAfterFresh] CONSECUTIVE fresh
 *    samples (any non-fresh poll resets the count), so a flapping bus never flaps the source. The strap
 *    client is then released ([HrSink.stopBle]). While the strap delivers nothing for [maxAgeMs], a fresh
 *    Health sample is still passed on (a reading beats none) without counting as a switch.
 *  - Health says no contact: [HrSink.noContact] (only when Health is the source).
 *  - Link: connected while Health is alive (a fresh or no-contact sample within [fallbackAfterMs]) or the strap is linked
 *    or still getting [bleGraceMs] to connect after it was started. Lost both: `link(false)`, which the
 *    recorder turns into today's HR_DISCONNECTED fault.
 *
 * Time is the injected [clock], which must be monotonic (elapsedRealtime). MAIN THREAD ONLY: the
 * caller posts every event here (HsHrFeed does). No locks, so no lock order against the recorder.
 */
class HrSourceSelector(
    private val clock: () -> Long,
    private val sink: HrSink,
    private val note: (String) -> Unit = {},
    private val fallbackAfterMs: Long = LiveHrContract.FALLBACK_AFTER_MS,
    private val maxAgeMs: Long = LiveHrContract.MAX_AGE_MS,
    private val switchBackAfterFresh: Int = LiveHrContract.SWITCH_BACK_AFTER_FRESH,
    private val bleGraceMs: Long = BLE_GRACE_MS,
) {
    enum class Source { HS, STRAP }

    var source: Source = Source.HS
        private set

    private var started = false
    @Volatile private var stopped = false
    private var hsEverAlive = false
    private var lastHsFreshAt = 0L
    private var lastHsAliveAt = 0L
    private var freshStreak = 0
    private var bleRunning = false
    private var bleStartedAt = 0L
    private var bleLinked = false
    private var lastBleAt: Long? = null
    private var linked = false

    /** Begins the "no fresh sample" clock. Idempotent. */
    fun start() {
        if (started || stopped) return
        started = true
        lastHsFreshAt = clock()
        lastHsAliveAt = lastHsFreshAt
    }

    /** After this every event is ignored (recording finished). The caller releases the strap client itself. */
    fun stop() {
        stopped = true
    }

    /** At least once per [LiveHrContract.POLL_MS]: fallback and link decisions that need no event. */
    fun tick() {
        if (!started || stopped) return
        val now = clock()
        maybeFallback(now)
        updateLink(now)
    }

    /** No fresh Health sample for [fallbackAfterMs]: start the strap client, once. Always runs before [updateLink]. */
    private fun maybeFallback(now: Long) {
        if (!bleRunning && now - lastHsFreshAt >= fallbackAfterMs) {
            bleRunning = true
            bleStartedAt = now
            freshStreak = 0
            source = Source.STRAP
            note("hr source -> strap: no fresh Health Supreme sample for ${now - lastHsFreshAt}ms")
            sink.startBle()
        }
    }

    /** A fresh Health sample (already validated by [LiveHrReply.parse]). */
    fun onHsFresh(bpm: Int) {
        if (!started || stopped) return
        val now = clock()
        lastHsFreshAt = now
        lastHsAliveAt = now
        hsEverAlive = true
        if (source == Source.HS) {
            sink.reading(HrReading(now, bpm))
        } else {
            freshStreak++
            if (freshStreak >= switchBackAfterFresh) {
                source = Source.HS
                bleRunning = false
                bleLinked = false
                freshStreak = 0
                lastBleAt = null
                note("hr source -> Health Supreme: $switchBackAfterFresh fresh samples in a row")
                sink.stopBle()
                sink.reading(HrReading(now, bpm))
            } else if (lastBleAt.let { it == null || now - it >= maxAgeMs }) {
                sink.reading(HrReading(now, bpm))
            }
        }
        updateLink(now)
    }

    /** Health answered but the strap has no skin contact. */
    fun onHsNoContact() {
        if (!started || stopped) return
        freshStreak = 0
        // Health answered: it is alive for the link (not fresh for the fallback timer).
        lastHsAliveAt = clock()
        hsEverAlive = true
        if (source == Source.HS) sink.noContact()
        updateLink(lastHsAliveAt)
    }

    /** Anything else from a poll: stale, none, invalid, refused, failed call. Not a fresh sample. */
    fun onHsNotFresh() {
        if (!started || stopped) return
        freshStreak = 0
        val now = clock()
        maybeFallback(now) // the poll can land before the next tick: hand over before judging the link
        updateLink(now)
    }

    fun onBleReading(reading: HrReading) {
        if (!started || stopped || !bleRunning) return
        lastBleAt = clock()
        if (source == Source.STRAP) sink.reading(reading)
    }

    fun onBleNoContact() {
        if (!started || stopped || !bleRunning) return
        if (bleLinked) lastBleAt = clock() // a disconnect during the hunt is not a strap delivering
        if (source == Source.STRAP) sink.noContact()
    }

    fun onBleLink(connected: Boolean) {
        if (!started || stopped || !bleRunning) return
        bleLinked = connected
        updateLink(clock())
    }

    private fun updateLink(now: Long) {
        val hsAlive = hsEverAlive && now - lastHsAliveAt < fallbackAfterMs
        // The grace only HOLDS a link that is already up through the handover; it never creates one.
        val strapAlive = bleRunning && (bleLinked || (linked && now - bleStartedAt < bleGraceMs))
        val now1 = hsAlive || strapAlive
        if (now1 != linked) {
            linked = now1
            sink.link(now1)
        }
    }

    companion object {
        /** How long a just-started strap hunt may take before "both lost" is reported. Not part of the contract. */
        const val BLE_GRACE_MS = 10_000L
    }
}

/** What the selector drives; the recorder implements it. All calls on the main thread. */
interface HrSink {
    fun reading(reading: HrReading)
    fun noContact()
    fun link(connected: Boolean)
    fun startBle()
    fun stopBle()
}
