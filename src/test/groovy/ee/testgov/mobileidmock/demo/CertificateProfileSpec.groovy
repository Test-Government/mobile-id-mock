package ee.testgov.mobileidmock.demo

import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.EidTestPkiCertificateProvider
import ee.testgov.mobileidmock.pki.LeafType
import ee.testgov.mobileidmock.pki.PersonName
import ee.testgov.mobileidmock.pki.TestCertificateProvider
import ee.testgov.mobileidmock.pki.TestCerts
import spock.lang.Requires
import spock.lang.Specification

import java.time.Duration

/**
 * The certificate profiles of the fixtures ({@link CertificateProfile}).
 *
 * <p>The certificates of the tests are built from those profiles ({@link TestCerts#fromProfile}), so
 * reading the profile of such a certificate and getting the same profile back is a round trip: it
 * proves that the reader and the builder agree on everything a profile holds, and nothing about DEMO.
 * The comparison with DEMO that matters is the last case: a leaf of ee-eid-test-pki, which the mock
 * serves outside the tests, against DEMO's profile. It needs a PKI to ask and runs where there is one
 * ({@code MID_PKI_BASE_URL}: scripts/e2e.sh sets it to the PKI of its cluster).
 */
class CertificateProfileSpec extends Specification {

    static final PersonName NAME = new PersonName(TestAccounts.GIVEN_NAME, TestAccounts.SURNAME)

    def "round trip: a certificate built from the profile in #name (#type) reads back as that profile, the issuer's own aside"() {
        given:
        Map fixture = Fixtures.read(name)
        Map profile = fixture.exchanges.findResult { it.facts?.certificate } as Map
        def who = DemoCase.all().find { it.name == name }.persona.onMock

        when:
        def leaf = TestCertificateProvider.forFixture(fixture).forIdentity(who.country, who.nationalIdentityNumber, type, NAME)

        then:
        CertificateProfile.differences(CertificateProfile.withoutIssuersOwn(profile),
                CertificateProfile.withoutIssuersOwn(CertificateProfile.of(leaf.certificate(), who))) == []

        where:
        name                                 | type
        "certificate-ok-eidq2021e"           | LeafType.SIGN
        "certificate-ok-eidq2021e-lt"        | LeafType.SIGN
        "certificate-ok-eidsk2016"           | LeafType.SIGN
        "certificate-ok-esteidsk2015"        | LeafType.SIGN
        "certificate-ok-rsa"                 | LeafType.SIGN
        "certificate-user-cancelled"         | LeafType.SIGN
        "authentication-ok-eidq2021e-sha256" | LeafType.AUTH
        "authentication-ok-rsa-sha512"       | LeafType.AUTH
    }

    def "a certificate that is built differently does not have the profile"() {
        given:
        def who = Persona.EIDQ_2021E.onMock
        def leaf = TestCerts.selfSigned(who.country, who.nationalIdentityNumber, NAME)

        when:
        def differences = CertificateProfile.differences(
                CertificateProfile.withoutIssuersOwn(Fixtures.certificateProfile("certificate-ok-eidq2021e")),
                CertificateProfile.withoutIssuersOwn(CertificateProfile.of(leaf.certificate(), who)))

        then: "the plain self-signed leaf has another serial number length, issuer name and validity, and no extensions"
        differences*.takeBefore(":") as Set == ["serialNumberBytes", "issuer", "validity", "extensions"] as Set
    }

    def "a profile keeps nothing of the person"() {
        given:
        def who = Persona.EIDQ_2021E_LT.onMock
        def leaf = new TestCertificateProvider().forIdentity(who.country, who.nationalIdentityNumber, LeafType.AUTH, NAME)

        when:
        String profile = Template.JSON.writeValueAsString(CertificateProfile.of(leaf.certificate(), who))

        then:
        [who.nationalIdentityNumber, NAME.givenName(), NAME.surname(), leaf.certificateBase64(),
         leaf.certificate().serialNumber.toString(16), leaf.certificate().publicKey.encoded.encodeHex().toString()].every { !profile.contains(it) }
        profile.contains('"value":"{givenName},{surname}"')
        profile.contains('"value":"PNO{country}-{nationalIdentityNumber}"')
    }

    @Requires(value = { System.getenv("MID_PKI_BASE_URL") },
            reason = "needs an ee-eid-test-pki with a Mobile-ID issuer to ask for a leaf: set MID_PKI_BASE_URL to its management API (and MID_PKI_CA, if the issuer is not community-eidq2021e).")
    def "a certificate of ee-eid-test-pki has the profile of DEMO's in #name (#type), the issuer's own aside"() {
        given:
        def who = Persona.EIDQ_2021E.onMock
        def pki = new EidTestPkiCertificateProvider(System.getenv("MID_PKI_BASE_URL"), System.getenv("MID_PKI_CA") ?: "community-eidq2021e", Duration.ofSeconds(30))

        when:
        def leaf = pki.forIdentity(who.country, who.nationalIdentityNumber, type, NAME)

        then:
        CertificateProfile.differences(CertificateProfile.withoutIssuersOwn(Fixtures.certificateProfile(name)),
                CertificateProfile.withoutIssuersOwn(CertificateProfile.of(leaf.certificate(), who))) == []

        where:
        name                                 | type
        "certificate-ok-eidq2021e"           | LeafType.SIGN
        "authentication-ok-eidq2021e-sha256" | LeafType.AUTH
    }
}
