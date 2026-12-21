package app.runsolo

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** The provider's synthesis payload and caller checks. Mirrors test/fixtures/session_synthesis_v1.json (the Dart test reads the file). */
class SessionSynthesisSignalsTest {
    @get:Rule val tmp = TemporaryFolder()

    private val now = 1766044400L

    private fun base(vararg over: Pair<String, Any?>): Map<String, Any?> {
        val m = mutableMapOf<String, Any?>(
            "v" to 1, "app" to "run", "id" to "run-0001-abcd",
            "start_ts" to 1766040000L, "end_ts" to 1766043600L,
            "strain" to 11.4, "covered" to 0.99,
            "final" to true, "scored_at" to 1766044200L, "sent_at" to 1766044201L,
        )
        for ((k, v) in over) if (v == null) m.remove(k) else m[k] = v
        return m
    }

    private fun parse(m: Map<String, Any?>) = SessionSynthesisSignals.parse(m, now)

    private fun full() = base(
        "avg_hr" to 142, "max_hr" to 171, "zone_s" to intArrayOf(120, 900, 1800, 700, 80),
        "hrr60_bpm" to 28, "recovery_eta_h" to 18,
    )

    // ---- the fixture's cases ----

    @Test fun runFinalFull() {
        val s = parse(full())!!
        assertEquals(listOf(120, 900, 1800, 700, 80), s.zoneS)
        assertEquals(142, s.avgHr)
        assertEquals(171, s.maxHr)
        assertEquals(28, s.hrr60Bpm)
        assertEquals(18, s.recoveryEtaH)
        assertTrue(s.isFinal)
    }

    @Test fun runPartialFirstPush() {
        val s = parse(base("strain" to 10.9, "covered" to 0.86, "final" to false, "scored_at" to 1766043700L, "sent_at" to 1766043701L))!!
        assertFalse(s.isFinal)
        assertNull(s.avgHr)
        assertNull(s.zoneS)
    }

    @Test fun runFinalNoHrr() = assertNull(parse(base("avg_hr" to 142, "max_hr" to 171, "zone_s" to intArrayOf(120, 900, 1800, 700, 80)))!!.hrr60Bpm)

    @Test fun gymReceiverIsRefused() = assertNull(parse(base("app" to "gym")))
    @Test fun coveredTooLow() = assertNull(parse(base("covered" to 0.79)))
    @Test fun strainOver21() = assertNull(parse(base("strain" to 21.5)))
    @Test fun maxBelowAvg() = assertNull(parse(base("avg_hr" to 150, "max_hr" to 140)))
    @Test fun zoneWrongLength() = assertNull(parse(base("zone_s" to intArrayOf(120, 900, 1800, 700))))
    @Test fun zoneNegative() = assertNull(parse(base("zone_s" to intArrayOf(120, -1, 1800, 700, 80))))
    @Test fun zoneSumOverDuration() = assertNull(parse(base("zone_s" to intArrayOf(1000, 1000, 1000, 1000, 1000))))
    @Test fun hrrOver120() = assertNull(parse(base("hrr60_bpm" to 121)))
    @Test fun etaOver96() = assertNull(parse(base("recovery_eta_h" to 97)))
    @Test fun endBeforeStart() = assertNull(parse(base("start_ts" to 1766043600L, "end_ts" to 1766040000L)))
    @Test fun badVersion() = assertNull(parse(base("v" to 2)))
    @Test fun badId() = assertNull(parse(base("id" to "a/b")))
    @Test fun missingFinal() = assertNull(parse(base("final" to null)))

    // ---- beyond the fixture: wrong types never read as absent ----

    @Test fun aPresentWrongTypedOptionalIsRefusedNotIgnored() {
        assertNull(parse(base("avg_hr" to 142L)))
        assertNull(parse(base("avg_hr" to "142")))
        assertNull(parse(base("max_hr" to 171.0)))
        assertNull(parse(base("hrr60_bpm" to "28")))
        assertNull(parse(base("recovery_eta_h" to 18L)))
        assertNull(parse(base("zone_s" to longArrayOf(1, 2, 3, 4, 5))))
        assertNull(parse(base("zone_s" to listOf(1, 2, 3, 4, 5))))
        assertNull(parse(base("zone_s" to "1,2,3,4,5")))
    }

    @Test fun versionMustBeAnInt() {
        assertNull(parse(base("v" to 1L)))
        assertNull(parse(base("v" to 1.0)))
    }

    @Test fun skewAndSpan() {
        assertNull(parse(base("scored_at" to now + 301)))
        assertNull(parse(base("sent_at" to now + 301)))
        assertNotNull(parse(base("sent_at" to now + 300)))
        assertNull(parse(base("start_ts" to 1766043600L - 24 * 3600 - 1, "end_ts" to 1766043600L)))
        assertNotNull(parse(base("start_ts" to 1766043600L - 24 * 3600, "end_ts" to 1766043600L)))
    }

    @Test fun nonFiniteNumbersAreRefused() {
        assertNull(parse(base("strain" to Double.NaN)))
        assertNull(parse(base("covered" to Double.POSITIVE_INFINITY)))
        assertNull(parse(base("strain" to -0.1)))
    }

    @Test fun zoneSumEdge() {
        // duration 3600 + 60 allowed, one over refused.
        assertNotNull(parse(base("zone_s" to intArrayOf(1000, 1000, 1000, 600, 60))))
        assertNull(parse(base("zone_s" to intArrayOf(1000, 1000, 1000, 600, 61))))
        assertNull(parse(base("zone_s" to intArrayOf(86401, 0, 0, 0, 0))))
    }

    @Test fun zoneSumDoesNotOverflow() {
        assertNull(parse(base("zone_s" to intArrayOf(86400, 86400, 86400, 86400, 86400))))
    }

    @Test fun jsonCarriesWhatIsPresentAndNothingElse() {
        val j = parse(full())!!.toJson()
        assertTrue(j.contains("\"zone_s\":[120,900,1800,700,80]"))
        assertTrue(j.contains("\"hrr60_bpm\":28"))
        assertTrue(j.contains("\"final\":true"))
        val partial = parse(base("final" to false))!!.toJson()
        for (k in listOf("avg_hr", "max_hr", "zone_s", "hrr60_bpm", "recovery_eta_h")) assertFalse(partial.contains(k))
        assertTrue(partial.contains("\"final\":false"))
    }

    // ---- intake: the caller check comes first ----

    private val hs = "xyz.taiaroa.healthsupreme"
    private val good = SessionStrainAllowlist.HS_CERTS

    private fun intake(pkgs: List<String>, certs: (String) -> Set<String>?, extras: () -> Map<String, Any?>?) =
        SessionSynthesisSignals.intake(pkgs, certs, extras, now)

    @Test fun healthWithItsCertIsAccepted() {
        val out = intake(listOf(hs), { good }) { full() }
        assertTrue(out is SessionSynthesisSignals.Outcome.Accepted)
    }

    @Test fun aWrongCallerNeverHasItsPayloadRead() {
        var read = 0
        val reader = { read++; full() }
        val wrong = listOf(
            intake(listOf("evil.app"), { good }, reader),
            intake(listOf("$hs.debug"), { good }, reader),
            intake(listOf(hs), { setOf("00".repeat(32)) }, reader),
            intake(listOf(hs), { null }, reader),
            intake(listOf(hs, "evil.app"), { good }, reader),
            intake(emptyList(), { good }, reader),
        )
        for (o in wrong) assertEquals(SessionSynthesisSignals.Outcome.Rejected("caller"), o)
        assertEquals(0, read)
    }

    @Test fun anUnreadableOrInvalidPayloadIsRefusedAsPayload() {
        assertEquals(SessionSynthesisSignals.Outcome.Rejected("payload"), intake(listOf(hs), { good }) { null })
        assertEquals(SessionSynthesisSignals.Outcome.Rejected("payload"), intake(listOf(hs), { good }) { base("app" to "gym") })
    }

    // ---- its own queue: a synthesis never evicts a strain ----

    @Test fun synthesisAndStrainQueuesAreIndependentFiles() {
        val strain = SessionStrainQueue(File(tmp.root, "session_strain.q"), max = 2)
        val synth = SessionStrainQueue(File(tmp.root, "session_synthesis.q"), max = 2)
        strain.append("{\"s\":1}")
        for (i in 1..5) synth.append("{\"n\":$i}")
        assertEquals(1, strain.peek().size)
        assertEquals(listOf("{\"n\":4}", "{\"n\":5}"), synth.peek().map { it.json })
    }
}
