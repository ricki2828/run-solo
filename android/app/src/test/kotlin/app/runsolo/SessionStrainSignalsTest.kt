package app.runsolo

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The provider's payload and caller checks. Mirrors test/fixtures/session_strain_v1.json (the Dart test reads the file). */
class SessionStrainSignalsTest {
    private val now = 1766044100L

    private fun base(vararg over: Pair<String, Any?>): Map<String, Any?> {
        val m = mutableMapOf<String, Any?>(
            "v" to 1, "app" to "run", "id" to "run-0001-abcd",
            "start_ts" to 1766040000L, "end_ts" to 1766043600L,
            "strain" to 11.4, "covered" to 0.99, "avg_hr" to 142,
            "final" to true, "scored_at" to 1766044000L, "sent_at" to 1766044001L,
        )
        for ((k, v) in over) if (v == null) m.remove(k) else m[k] = v
        return m
    }

    private fun parse(m: Map<String, Any?>, expectApp: String? = "run") =
        SessionStrainSignals.parse(m, now, expectApp)

    @Test fun fixtureRunFinal() {
        val s = parse(base())!!
        assertEquals("run-0001-abcd", s.id)
        assertEquals(11.4, s.strain, 0.0)
        assertEquals(142, s.avgHr)
        assertTrue(s.isFinal)
    }

    @Test fun fixtureRunPartial() = assertNotNull(parse(base("strain" to 9.0, "covered" to 0.85, "final" to false)))
    @Test fun fixtureNoAvgHr() = assertNull(parse(base("avg_hr" to null))!!.avgHr)

    @Test fun gymIsContractValidButNotRuns() {
        val gym = base("app" to "gym", "id" to "gym-0001-abcd")
        assertNotNull(parse(gym, expectApp = null))
        assertNull(parse(gym))
    }

    @Test fun fixtureRejects() {
        assertNull(parse(base("covered" to 0.79)))
        assertNull(parse(base("strain" to 21.5)))
        assertNull(parse(base("strain" to "NaN")))
        assertNull(parse(base("end_ts" to 1766039000L)))
        assertNull(parse(base("v" to 2)))
        assertNull(parse(base("id" to "a b")))
        assertNull(parse(base("final" to null)))
        assertNull(parse(base("scored_at" to 4102444800L)))
    }

    @Test fun boundsBeyondTheFixture() {
        assertNull(parse(base("strain" to Double.NaN)))
        assertNull(parse(base("strain" to Double.POSITIVE_INFINITY)))
        assertNull(parse(base("strain" to -0.1)))
        assertNull(parse(base("covered" to 1.01)))
        assertNull(parse(base("avg_hr" to 29)))
        assertNull(parse(base("avg_hr" to 251)))
        assertNull(parse(base("id" to "abcdefg")))
        assertNull(parse(base("id" to "a".repeat(65))))
        assertNull(parse(base("start_ts" to 1766044000L - 24 * 3600 - 1, "end_ts" to 1766044000L)))
        assertNull(parse(base("start_ts" to now + 301)))
        assertNull(parse(base("sent_at" to now + 301)))
        assertNull(parse(base("final" to "true")))
    }

    @Test fun versionMustBeAnInt() {
        assertNull(parse(base("v" to 1L)))
        assertNull(parse(base("v" to 1.0)))
        assertNull(parse(base("sent_at" to 0L)))
        assertNull(parse(base("avg_hr" to 142L)))
    }

    @Test fun negativeZeroStrainBecomesZero() {
        val s = parse(base("strain" to -0.0))!!
        assertTrue(1.0 / s.strain > 0)
        assertTrue(s.toJson().contains("\"strain\":0.0"))
    }

    @Test fun edgesAccepted() {
        assertNotNull(parse(base("covered" to 0.8)))
        assertNotNull(parse(base("covered" to 1.0)))
        assertNotNull(parse(base("strain" to 0.0)))
        assertNotNull(parse(base("strain" to 21.0)))
        assertNotNull(parse(base("avg_hr" to 30)))
        assertNotNull(parse(base("avg_hr" to 250)))
        assertNotNull(parse(base("start_ts" to 1766044000L - 24 * 3600, "end_ts" to 1766044000L)))
        assertNotNull(parse(base("sent_at" to now + 300)))
    }

    @Test fun jsonCarriesTheFieldsAndNothingElse() {
        val j = parse(base())!!.toJson()
        assertTrue(j.contains("\"id\":\"run-0001-abcd\""))
        assertTrue(j.contains("\"strain\":11.4"))
        assertTrue(j.contains("\"final\":true"))
        assertTrue(j.contains("\"scored_at\":1766044000"))
        assertFalse(parse(base("avg_hr" to null))!!.toJson().contains("avg_hr"))
    }

    private val hs = "xyz.taiaroa.healthsupreme"
    private val good = SessionStrainAllowlist.HS_CERTS
    private fun allowed(pkgs: List<String>, certs: (String) -> Set<String>?) =
        SessionStrainSignals.callerAllowed(pkgs, certsOf = certs)

    @Test fun healthWithItsCertIsAllowed() = assertTrue(allowed(listOf(hs)) { good })

    @Test fun callerFailsClosed() {
        assertFalse(allowed(emptyList()) { good })
        assertFalse(allowed(listOf(hs)) { null })
        assertFalse(allowed(listOf(hs)) { emptySet() })
        assertFalse(allowed(listOf(hs)) { setOf("00".repeat(32)) })
        assertFalse(allowed(listOf(hs)) { good + "00".repeat(32) })
    }

    @Test fun packageNameMustBeExact() {
        assertFalse(allowed(listOf("$hs.debug")) { good })
        assertFalse(allowed(listOf("${hs}x")) { good })
        assertFalse(allowed(listOf("app.runsolo")) { good })
    }

    @Test fun everyPackageOfASharedUidMustPass() {
        assertFalse(allowed(listOf(hs, "evil.app")) { good })
        assertFalse(allowed(listOf(hs, "evil.app")) { if (it == hs) good else null })
    }

    @Test fun callingPackageNeverNarrowsASharedUid() {
        val uid = listOf(hs, "evil.app")
        // Evil names Health as the caller: the whole uid is still checked, and fails.
        val checked = SessionStrainSignals.packagesToCheck(uid, hs)
        assertEquals(uid, checked)
        assertFalse(allowed(checked) { good })
        // A named package that is not the uid's: nothing allowed.
        assertTrue(SessionStrainSignals.packagesToCheck(listOf(hs), "evil.app").isEmpty())
        assertFalse(allowed(SessionStrainSignals.packagesToCheck(listOf(hs), "evil.app")) { good })
        // Honest single-package caller, named or not.
        assertTrue(allowed(SessionStrainSignals.packagesToCheck(listOf(hs), hs)) { good })
        assertTrue(allowed(SessionStrainSignals.packagesToCheck(listOf(hs), null)) { good })
    }
}
