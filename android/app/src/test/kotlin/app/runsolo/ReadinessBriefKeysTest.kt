package app.runsolo

import android.os.Bundle
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Every key of a valid reply in `test/fixtures/readiness_brief_v1.json` reaches Dart, except the one the contract says to ignore. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ReadinessBriefKeysTest {
    @Test
    fun `no contract key is dropped on the way to Dart`() {
        val f = listOf("../../test/fixtures/readiness_brief_v1.json", "test/fixtures/readiness_brief_v1.json")
            .map(::File).firstOrNull { it.exists() } ?: error("fixture not found from ${File(".").absolutePath}")
        val cases = JSONObject(f.readText()).getJSONArray("cases")
        val seen = mutableSetOf<String>()
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            if (!c.optBoolean("valid") || c.getString("name") == "unknown_extra_key_ignored") continue
            val reply = c.getJSONObject("reply")
            val b = Bundle()
            for (k in reply.keys()) {
                when (val v = reply.get(k)) {
                    is Boolean -> b.putBoolean(k, v)
                    is Int -> b.putInt(k, v)
                    is Long -> b.putLong(k, v)
                    is Number -> b.putDouble(k, v.toDouble())
                    is String -> b.putString(k, v)
                    else -> error("$k: $v")
                }
            }
            val keys = reply.keys().asSequence().toSet()
            assertEquals(c.getString("name"), keys, ReadinessBrief.toMap(b)!!.keys)
            seen += keys
        }
        assertTrue("the fixture covers the day", "readiness_day" in seen && "score_day" in seen)
    }
}
