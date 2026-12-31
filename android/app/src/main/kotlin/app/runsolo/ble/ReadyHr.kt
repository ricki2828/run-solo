package app.runsolo.ble

import app.runsolo.core.model.HrReading

/** The heart-rate link Start/Ready shows: is there one, and its last bpm (null = linked, no reading). */
data class HrLinkStatus(val connected: Boolean, val bpm: Int?)

/**
 * Heart rate on Start/Ready while Health Supreme owns the strap. A run gets its heart rate from
 * Health ([HsHrFeed]), but Ready used to look only at the direct strap link, which is deliberately
 * not opened then ([app.runsolo.platform.RecorderApiImpl.startStrapHunt]): the chip said CONNECTING
 * for as long as Ready was open. This runs the same feed, with the same rules, before the run:
 * Health first, the strap directly only after 5 s without a fresh sample ([HrSourceSelector]).
 *
 * MAIN THREAD ONLY. Health keeps ONE lease (the last `live_start` wins), so [stop] this before the
 * recorder starts its own feed. A `live_start` still in flight then can take the lease once more; the
 * recorder's next poll is told `lease` and starts again a second later.
 *
 * The strap client is not listened to here ([BleHrClient.listener] is the recorder's): its own state
 * is read in [status].
 */
class ReadyHr(
    private val strapWanted: () -> Unit,
    private val strapReleased: () -> Unit,
    makeFeed: (HrSink) -> HsHrFeed,
) : HrSink {
    private var stopped = false
    private var linked = false
    private var bpm: Int? = null

    /** The feed fell back to the strap and holds it. */
    private var onStrap = false

    private val feed = makeFeed(this)

    fun start() {
        if (stopped) return
        current?.stop() // one lease: never two of these polling
        current = this
        feed.start()
    }

    /** Ends the lease and silences the feed. A strap it wanted stays wanted: the caller lets go of it. Idempotent. */
    fun stop() {
        if (stopped) return
        stopped = true
        if (current === this) current = null
        feed.stop()
    }

    /** The link of the source in use: Health's, or the strap's own ([direct]) while the feed is on the strap and it is up. */
    fun status(direct: HrLinkStatus): HrLinkStatus =
        if (linked && !(onStrap && direct.connected)) HrLinkStatus(true, bpm) else direct

    override fun reading(reading: HrReading) {
        if (!stopped) bpm = reading.bpm
    }

    override fun noContact() {
        bpm = null
    }

    override fun link(connected: Boolean) {
        linked = connected
        if (!connected) bpm = null
    }

    override fun startBle() {
        if (stopped || onStrap) return
        onStrap = true
        strapWanted()
    }

    override fun stopBle() {
        if (stopped || !onStrap) return
        onStrap = false
        strapReleased()
    }

    companion object {
        /** The one on Start/Ready now; null during a run, off Ready, and whenever Health is not the source. */
        var current: ReadyHr? = null
            private set
    }
}
