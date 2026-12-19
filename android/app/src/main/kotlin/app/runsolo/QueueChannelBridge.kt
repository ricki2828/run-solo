package app.runsolo

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Dart's end of one [SessionStrainQueue] file: `peek` returns what the provider accepted, `ack` removes what Dart has
 * stored. [poke] tells a running Dart side there is something new; it never starts an engine (a cold start drains on
 * launch). [SessionStrainBridge] and [SessionSynthesisBridge] are two of these (own channel, own file), so a fix here
 * reaches both. They share one I/O thread: every queue operation takes the queue's one process-wide lock anyway.
 */
class QueueChannelBridge(private val channelName: String, private val fileName: String) {
    private val main = Handler(Looper.getMainLooper())

    @Volatile
    private var channel: MethodChannel? = null
    private var messenger: BinaryMessenger? = null

    fun queue(context: Context): SessionStrainQueue =
        SessionStrainQueue(File(context.applicationContext.filesDir, fileName))

    fun register(messenger: BinaryMessenger, context: Context) {
        this.messenger = messenger
        val app = context.applicationContext
        val ch = MethodChannel(messenger, channelName)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "peek" -> IO.execute {
                    try {
                        val out = queue(app).peek().map { mapOf("seq" to it.seq, "json" to it.json) }
                        main.post { result.success(out) }
                    } catch (e: Exception) {
                        main.post { result.error("queue", e.message, null) }
                    }
                }
                "ack" -> {
                    val seq = (call.argument<Number>("seq") ?: 0).toLong()
                    // Sequence numbers start at 1: anything else removes nothing, so it must not rewrite the file.
                    if (seq <= 0L) {
                        result.success(null)
                    } else {
                        IO.execute {
                            try {
                                queue(app).ack(seq)
                                main.post { result.success(null) }
                            } catch (e: Exception) {
                                main.post { result.error("queue", e.message, null) }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
    }

    /** The engine is going away: no poke may reach a dead messenger. */
    fun unregister(messenger: BinaryMessenger) {
        // A newer engine may already have registered: leave that one alone.
        if (this.messenger !== messenger) return
        channel?.setMethodCallHandler(null)
        channel = null
        this.messenger = null
    }

    /** Called from a binder thread: hops to the main looper. A no-op when no engine is up. */
    fun poke() {
        main.post { channel?.invokeMethod("poke", null) }
    }

    private companion object {
        // peek and ack fsync: never on the UI thread.
        val IO: java.util.concurrent.ExecutorService = java.util.concurrent.Executors.newSingleThreadExecutor()
    }
}
