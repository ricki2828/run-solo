package app.runsolo

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger

/** Dart's end of the `session_strain` queue (see [QueueChannelBridge]). */
object SessionStrainBridge {
    private val bridge = QueueChannelBridge("app.runsupreme/session_strain", "session_strain.q")

    fun queue(context: Context): SessionStrainQueue = bridge.queue(context)

    fun register(messenger: BinaryMessenger, context: Context) = bridge.register(messenger, context)

    fun unregister(messenger: BinaryMessenger) = bridge.unregister(messenger)

    fun poke() = bridge.poke()
}
