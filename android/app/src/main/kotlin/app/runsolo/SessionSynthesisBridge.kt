package app.runsolo

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger

/**
 * Dart's end of the `session_synthesis` queue: its own file, so a synthesis never evicts a strain, and its own
 * channel, so its poke never shares a handler with the strain channel (see [QueueChannelBridge]).
 */
object SessionSynthesisBridge {
    private val bridge = QueueChannelBridge("app.runsupreme/session_synthesis", "session_synthesis.q")

    fun queue(context: Context): SessionStrainQueue = bridge.queue(context)

    fun register(messenger: BinaryMessenger, context: Context) = bridge.register(messenger, context)

    fun unregister(messenger: BinaryMessenger) = bridge.unregister(messenger)

    fun poke() = bridge.poke()
}
