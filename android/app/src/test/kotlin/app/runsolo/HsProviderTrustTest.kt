package app.runsolo

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Who may receive Run's calls: only Health Supreme, by package AND signing cert. A spoofed provider gets nothing. */
class HsProviderTrustTest {
    private val hsCert = SessionStrainAllowlist.HS_CERTS.first()

    @Test fun healthSupremeWithItsCertIsTrusted() =
        assertTrue(HsProviderTrust.isTrusted({ SessionStrainAllowlist.HS_PACKAGE }, { setOf(hsCert) }))

    @Test fun providerMissingIsNotTrusted() =
        assertFalse(HsProviderTrust.isTrusted({ null }, { setOf(hsCert) }))

    @Test fun spoofedAuthorityWrongPackageIsNotTrustedEvenWithTheRightCert() =
        assertFalse(HsProviderTrust.isTrusted({ "evil.app" }, { setOf(hsCert) }))

    @Test fun debugSuffixPackageIsNotTrusted() =
        assertFalse(HsProviderTrust.isTrusted({ SessionStrainAllowlist.HS_PACKAGE + ".debug" }, { setOf(hsCert) }))

    @Test fun rightPackageWrongCertIsNotTrusted() =
        assertFalse(HsProviderTrust.isTrusted({ SessionStrainAllowlist.HS_PACKAGE }, { setOf("00".repeat(32)) }))

    @Test fun rightPackageOneGoodOneBadCertIsNotTrusted() =
        assertFalse(HsProviderTrust.isTrusted({ SessionStrainAllowlist.HS_PACKAGE }, { setOf(hsCert, "11".repeat(32)) }))

    @Test fun rightPackageNoCertsIsNotTrusted() {
        assertFalse(HsProviderTrust.isTrusted({ SessionStrainAllowlist.HS_PACKAGE }, { emptySet() }))
        assertFalse(HsProviderTrust.isTrusted({ SessionStrainAllowlist.HS_PACKAGE }, { null }))
    }

    @Test fun aLookupThatThrowsIsNotTrusted() =
        assertFalse(HsProviderTrust.isTrusted({ throw SecurityException("no") }, { setOf(hsCert) }))
}
