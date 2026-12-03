package app.runsolo

import android.content.Context
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class DiagnosticsFilesTest {
    private val context: Context = RuntimeEnvironment.getApplication()

    @Test
    fun `a crash is appended to the shared diagnostics dir`() {
        DiagnosticsFiles.crashFile(context).delete()
        DiagnosticsFiles.appendCrash(context, "main", IllegalStateException("boom"), "0.1.0", 1_000)
        val text = DiagnosticsFiles.crashFile(context).readText()
        assertTrue(text.contains("native thread=main app=0.1.0"))
        assertTrue(text.contains("IllegalStateException: boom"))
    }

    @Test
    fun `the chained handler records then calls the previous handler`() {
        val calls = mutableListOf<String>()
        val previous = Thread.UncaughtExceptionHandler { _, e -> calls += "prev:${e.message}" }
        DiagnosticsFiles.Chained(previous) { _, e -> calls += "rec:${e.message}" }
            .uncaughtException(Thread.currentThread(), RuntimeException("x"))
        assertEquals(listOf("rec:x", "prev:x"), calls)
    }

    @Test
    fun `the file is capped - older half dropped`() {
        val file = DiagnosticsFiles.crashFile(context)
        file.parentFile!!.mkdirs()
        file.writeText((0 until 4000).joinToString("\n") { "old line $it padding padding padding" } + "\n")
        assertTrue(file.length() > DiagnosticsFiles.MAX_BYTES)
        DiagnosticsFiles.appendCrash(context, "t", RuntimeException("new"), "v", 2_000)
        assertTrue(file.length() < DiagnosticsFiles.MAX_BYTES)
        assertTrue(file.readText().contains("RuntimeException: new"))
    }

    private val voiceFile get() = File(File(context.filesDir, DiagnosticsFiles.DIR), DiagnosticsFiles.VOICE_FILE)

    @Test
    fun `voice lines are appended and the file is trimmed past the cap`() {
        voiceFile.delete()
        DiagnosticsFiles.appendVoice(context, "abcdefgh-ijkl", listOf("1000 km:1 spoken"))
        assertEquals("abcdefgh 1000 km:1 spoken\n", voiceFile.readText())
        voiceFile.writeText((0 until 4000).joinToString("\n") { "old line $it padding padding padding" } + "\n")
        assertTrue(voiceFile.length() > DiagnosticsFiles.MAX_BYTES)
        DiagnosticsFiles.appendVoice(context, "abcdefgh-ijkl", listOf("2000 rep:2 toned:stale"))
        assertTrue(voiceFile.length() < DiagnosticsFiles.MAX_BYTES)
        assertTrue(voiceFile.readText().endsWith("abcdefgh 2000 rep:2 toned:stale\n"))
    }

    @Test
    fun `appending voice lines never throws`() {
        voiceFile.delete()
        voiceFile.mkdirs() // a directory where the file should be
        try {
            DiagnosticsFiles.appendVoice(context, "r", listOf("1 km:1 spoken"))
        } finally {
            voiceFile.deleteRecursively()
        }
    }

    @Test
    fun `exit tail is none without verdicts`() {
        assertEquals("(none)", DiagnosticsFiles.exitTail(context))
    }

    @Test
    fun `an OutOfMemoryError while recording still reaches the previous handler`() {
        val calls = mutableListOf<String>()
        val previous = Thread.UncaughtExceptionHandler { _, e -> calls += "prev:${e.message}" }
        DiagnosticsFiles.Chained(previous) { _, _ -> throw OutOfMemoryError("x") }
            .uncaughtException(Thread.currentThread(), RuntimeException("y"))
        assertEquals(listOf("prev:y"), calls)
    }

    @Test
    fun `install chains to the existing default handler and a second install is a no-op`() {
        val original = Thread.getDefaultUncaughtExceptionHandler()
        try {
            val calls = mutableListOf<String>()
            Thread.setDefaultUncaughtExceptionHandler { _, e -> calls += "prev:${e.message}" }
            DiagnosticsFiles.installCrashHandler(context, "0.1.0")
            val installed = Thread.getDefaultUncaughtExceptionHandler()
            assertTrue(installed is DiagnosticsFiles.Chained)
            DiagnosticsFiles.installCrashHandler(context, "0.1.0")
            assertTrue(Thread.getDefaultUncaughtExceptionHandler() === installed)
            installed!!.uncaughtException(Thread.currentThread(), RuntimeException("z"))
            assertEquals(listOf("prev:z"), calls)
        } finally {
            Thread.setDefaultUncaughtExceptionHandler(original)
        }
    }
}
