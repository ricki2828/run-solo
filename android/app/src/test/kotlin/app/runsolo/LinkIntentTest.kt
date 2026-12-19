package app.runsolo

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LinkIntentTest {
    @Test fun freshViewLinkIsAccepted() {
        assertTrue(LinkIntent.accept("android.intent.action.VIEW", "runsupreme", 0))
        assertTrue(LinkIntent.accept("android.intent.action.VIEW", "runsupreme", 0x10000000))
    }

    @Test fun relaunchFromRecentsIsIgnored() {
        val flags = LinkIntent.FLAG_LAUNCHED_FROM_HISTORY or 0x10000000
        assertFalse(LinkIntent.accept("android.intent.action.VIEW", "runsupreme", flags))
    }

    @Test fun otherActionsAndSchemesAreIgnored() {
        assertFalse(LinkIntent.accept("android.intent.action.MAIN", "runsupreme", 0))
        assertFalse(LinkIntent.accept(null, "runsupreme", 0))
        assertFalse(LinkIntent.accept("android.intent.action.VIEW", "https", 0))
        assertFalse(LinkIntent.accept("android.intent.action.VIEW", null, 0))
    }

    @Test fun flagMatchesAndroid() {
        assertEquals(android.content.Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY, LinkIntent.FLAG_LAUNCHED_FROM_HISTORY)
    }
}
