package app.runsolo

import java.io.File
import java.io.FileOutputStream

/**
 * Strains that [SiblingStrainProvider] accepted and Dart has not yet stored. The provider
 * cannot touch Dart's files safely, so it appends here; Dart [peek]s, stores, and only then
 * [ack]s, so a crash in between replays rather than loses (Dart's store is idempotent).
 *
 * One line per entry, `<seq>\t<json>`. Bounded: the oldest are dropped past [max]. Every change
 * rewrites a temp file and renames it over the queue, under one process-wide lock.
 */
class SessionStrainQueue(
    private val file: File,
    private val max: Int = 256,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    data class Entry(val seq: Long, val json: String)

    fun append(json: String): Long = synchronized(LOCK) {
        val all = read()
        val seq = maxOf((all.lastOrNull()?.seq ?: 0L) + 1, clock())
        write((all + Entry(seq, json)).takeLast(max))
        seq
    }

    fun peek(): List<Entry> = synchronized(LOCK) { read() }

    /** Removes every entry up to and including [throughSeq]. */
    fun ack(throughSeq: Long) = synchronized(LOCK) {
        write(read().filter { it.seq > throughSeq })
    }

    private fun read(): List<Entry> {
        if (!file.exists()) return emptyList()
        // Only a missing file is an empty queue: a read error propagates so an append or
        // ack never writes over entries it could not read.
        return file.readLines().mapNotNull { line ->
            val tab = line.indexOf('\t')
            val seq = if (tab > 0) line.substring(0, tab).toLongOrNull() else null
            if (seq == null) null else Entry(seq, line.substring(tab + 1))
        }
    }

    private fun write(entries: List<Entry>) {
        val tmp = File(file.parentFile, file.name + "." + java.util.UUID.randomUUID() + ".tmp")
        try {
            FileOutputStream(tmp).use { out ->
                out.write(entries.joinToString("") { "${it.seq}\t${it.json}\n" }.toByteArray())
                out.fd.sync()
            }
        } catch (e: java.io.IOException) {
            tmp.delete()
            throw e
        }
        // Replace in place: the live file is never deleted before the new one is in.
        try {
            java.nio.file.Files.move(
                tmp.toPath(), file.toPath(),
                java.nio.file.StandardCopyOption.REPLACE_EXISTING,
                java.nio.file.StandardCopyOption.ATOMIC_MOVE,
            )
        } catch (e: java.io.IOException) {
            tmp.delete()
            throw e
        }
    }

    companion object {
        /** Process-wide: the provider (binder threads) and the channel handler share the file. */
        private val LOCK = Any()
    }
}
