package app.runsolo.ble

import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/** `test/fixtures/live_hr_v1.json` (byte-identical to Health Supreme's copy), read from the repo. Needs Robolectric's org.json. */
object LiveHrFixture {
    val json: JSONObject by lazy {
        val candidates = listOf("../../test/fixtures/live_hr_v1.json", "test/fixtures/live_hr_v1.json")
        val f = candidates.map(::File).firstOrNull { it.exists() } ?: error("live_hr_v1.json not found from ${File(".").absolutePath}")
        JSONObject(f.readText())
    }

    fun array(group: String): List<JSONObject> {
        val a: JSONArray = json.getJSONObject("cases").getJSONArray(group)
        return (0 until a.length()).map { a.getJSONObject(it) }
    }

    /** A reply object as the map the parser takes: whole numbers as Int/Long, strings and booleans as is. */
    fun map(o: JSONObject?): Map<String, Any?>? {
        if (o == null) return null
        val out = HashMap<String, Any?>()
        for (k in o.keys()) {
            out[k] = when (val v = o.get(k)) {
                JSONObject.NULL -> null
                else -> v
            }
        }
        return out
    }

    fun lastSeq(c: JSONObject): Long? = if (c.isNull("last_seq")) null else c.getLong("last_seq")
}
