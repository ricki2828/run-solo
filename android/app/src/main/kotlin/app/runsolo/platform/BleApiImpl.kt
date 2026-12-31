package app.runsolo.platform

import android.content.Context
import app.runsolo.ble.BleHolder
import app.runsolo.ble.HrLinkStatus
import app.runsolo.ble.ReadyHr

class BleApiImpl(private val context: Context) : BleApi {
    private val client get() = BleHolder.client(context)

    override fun bleScan(callback: (Result<List<BleDevice>>) -> Unit) {
        client.scan { r ->
            callback(r.map { found -> found.map { BleDevice(address = it.address, name = it.name) } })
        }
    }

    override fun blePair(address: String) = client.pair(address)

    override fun bleForget() = client.forget()

    /** The strap's own link, or Health Supreme's while Start/Ready gets its heart rate there ([ReadyHr]). */
    override fun bleStatus(): BleStatus {
        val direct = HrLinkStatus(client.connected, client.lastHr)
        val shown = ReadyHr.current?.status(direct) ?: direct
        return BleStatus(
            connected = shown.connected,
            address = client.savedAddress,
            name = client.deviceName,
            lastHr = shown.bpm?.toLong(),
            adapterOn = client.adapterOn,
        )
    }
}
