package ee.testgov.mobileidmock.pki

import ee.testgov.mobileidmock.demo.Fixtures
import ee.testgov.mobileidmock.demo.Persona

import java.security.KeyStore
import java.util.concurrent.ConcurrentHashMap

/**
 * A {@link CertificateProvider} of the tests: no PKI is called. Its leaves are built after the
 * certificate profiles of the fixtures ({@link TestCerts#fromProfile}), one per identity and leaf type,
 * as the PKI keeps them. Unless a test says otherwise the profiles are those of DEMO's current chain
 * (fixtures {@code *-ok-eidq2021e*}), and for the mock's account that stands for DEMO's RSA-only user
 * those of that user (fixtures {@code *-ok-rsa*}). The CA a caller names is part of the identity, as
 * with the PKI, and changes nothing else about a leaf.
 */
class TestCertificateProvider implements CertificateProvider {

    /** The identity number of the account whose certificates have RSA keys here. */
    static final String RSA_ONLY_CODE = Persona.RSA_ONLY.onMock.nationalIdentityNumber
    static final String RSA_ONLY_PHONE = Persona.RSA_ONLY.onMock.phoneNumber

    private static final Map<LeafType, Map> EC = [(LeafType.SIGN): Fixtures.certificateProfile("certificate-ok-eidq2021e"),
                                                  (LeafType.AUTH): Fixtures.certificateProfile("authentication-ok-eidq2021e-sha256")]
    private static final Map<LeafType, Map> RSA = [(LeafType.SIGN): Fixtures.certificateProfile("certificate-ok-rsa"),
                                                   (LeafType.AUTH): Fixtures.certificateProfile("authentication-ok-rsa-sha512")]

    private final Map<LeafType, Map> profiles
    private final Map<String, CertAndKey> leaves = new ConcurrentHashMap<>()
    private final Map<String, TestCerts.Issuer> issuers = new ConcurrentHashMap<>()

    /** @param profiles the profile to build every leaf of a type after; a type without one keeps the default */
    TestCertificateProvider(Map<LeafType, Map> profiles = [:]) {
        this.profiles = profiles.findAll { it.value != null }
    }

    /** The provider for the replay of a fixture: its leaves have the profiles of the fixture's own certificates. */
    static TestCertificateProvider forFixture(Map fixture) {
        def profileOf = { Closure<Boolean> where -> fixture.exchanges.find { where(it) && it.facts?.certificate }?.facts?.certificate as Map }
        new TestCertificateProvider([(LeafType.SIGN): profileOf { it.request.path == "/certificate" },
                                     (LeafType.AUTH): profileOf { it.request.path.startsWith("/authentication/session/") }])
    }

    @Override
    CertAndKey forIdentity(String ca, String country, String nationalIdentityNumber, LeafType type, PersonName name) {
        leaves.computeIfAbsent("${ca}/${country}/${nationalIdentityNumber}/${type}".toString()) {
            Map profile = profiles[type] ?: (nationalIdentityNumber == RSA_ONLY_CODE ? RSA : EC)[type]
            def issuer = issuers.computeIfAbsent("${profile.issuer}/${profile.signatureAlgorithm.name}".toString()) { TestCerts.issuerFor(profile) }
            TestCerts.fromProfile(profile, issuer, country, nationalIdentityNumber, name)
        }
    }

    /** The CAs that issued a leaf so far, as a trust store. */
    KeyStore trustStore() {
        def keyStore = KeyStore.getInstance("PKCS12")
        keyStore.load(null, null)
        issuers.values().eachWithIndex { issuer, i -> keyStore.setCertificateEntry("issuer-${i}", issuer.certificate) }
        keyStore
    }
}
