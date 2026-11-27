package ee.testgov.mobileidmock

import ee.sk.mid.MidAuthenticationHashToSign
import ee.sk.mid.MidAuthenticationResponseValidator
import ee.sk.mid.MidClient
import ee.sk.mid.MidHashToSign
import ee.sk.mid.MidHashType
import ee.sk.mid.MidLanguage
import ee.sk.mid.exception.MidDeliveryException
import ee.sk.mid.exception.MidInvalidUserConfigurationException
import ee.sk.mid.exception.MidNotMidClientException
import ee.sk.mid.exception.MidPhoneNotAvailableException
import ee.sk.mid.exception.MidSessionNotFoundException
import ee.sk.mid.exception.MidSessionTimeoutException
import ee.sk.mid.exception.MidUnauthorizedException
import ee.sk.mid.exception.MidUserCancellationException
import ee.sk.mid.rest.dao.request.MidAuthenticationRequest
import ee.sk.mid.rest.dao.request.MidCertificateRequest
import ee.sk.mid.rest.dao.request.MidSessionStatusRequest
import ee.sk.mid.rest.dao.request.MidSignatureRequest
import ee.testgov.mobileidmock.config.MockConfig
import ee.testgov.mobileidmock.demo.Persona
import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.TestCertificateProvider

import java.security.Signature
import java.security.cert.X509Certificate

/**
 * Acceptance: SK's own {@code mid-rest-java-client} drives the mock through the certificate, signing and
 * authentication flows, parses every answer with its own classes, maps the outcomes of the mock's
 * accounts to its own exceptions and accepts the signatures.
 */
class ClientAcceptanceSpec extends MockSpec {

    TestCertificateProvider certs = new TestCertificateProvider()

    def "signing: certificate, session and a signature that verifies against the certificate (#keyType key, #hashType)"() {
        given:
        startMock(certs: certs)
        def client = client()
        def hash = MidHashToSign.newBuilder().withDataToHash("to be signed".bytes).withHashType(hashType).build()

        when: "the certificate is requested, then a signature"
        X509Certificate certificate = client.createMobileIdCertificate(client.mobileIdConnector.getCertificate(
                MidCertificateRequest.newBuilder().withPhoneNumber(phone).withNationalIdentityNumber(code).build()))
        def session = client.mobileIdConnector.sign(MidSignatureRequest.newBuilder()
                .withPhoneNumber(phone).withNationalIdentityNumber(code)
                .withHashToSign(hash).withLanguage(MidLanguage.EST).withDisplayText("Sign?").build())
        def status = client.sessionStatusPoller.fetchFinalSignatureSessionStatus(session.sessionID)
        def signature = client.createMobileIdSignature(status)

        then: "the session is complete and carries no certificate (the signing flow never does)"
        status.state == "COMPLETE"
        status.result == "OK"
        status.cert == null
        signature.algorithmName == algorithm

        and: "the value is a signature over the submitted hash, made with the key of the certificate"
        certificate.publicKey.algorithm == keyType
        verifies(certificate, hash, signature.value)
        !verifies(certificate, MidHashToSign.newBuilder().withDataToHash("something else".bytes).withHashType(hashType).build(), signature.value)

        where:
        phone          | code                                  | hashType           || keyType | algorithm
        OK_PHONE       | OK_CODE                               | MidHashType.SHA256 || "EC"    | "SHA256WithECEncryption"
        OK_PHONE       | OK_CODE                               | MidHashType.SHA384 || "EC"    | "SHA384WithECEncryption"
        OK_PHONE       | OK_CODE                               | MidHashType.SHA512 || "EC"    | "SHA512WithECEncryption"
        RSA_PHONE      | TestCertificateProvider.RSA_ONLY_CODE | MidHashType.SHA256 || "RSA"   | "SHA256WithRSAEncryption"
        RSA_PHONE      | TestCertificateProvider.RSA_ONLY_CODE | MidHashType.SHA512 || "RSA"   | "SHA512WithRSAEncryption"
    }

    def "authentication is accepted by SK's response validator (#phone)"() {
        given:
        startMock(certs: certs)
        def client = client()
        def hash = MidAuthenticationHashToSign.generateRandomHashOfType(MidHashType.SHA512)

        when:
        def session = client.mobileIdConnector.authenticate(MidAuthenticationRequest.newBuilder()
                .withPhoneNumber(phone).withNationalIdentityNumber(code)
                .withHashToSign(hash).withLanguage(MidLanguage.ENG).build())
        def status = client.sessionStatusPoller.fetchFinalAuthenticationSessionStatus(session.sessionID)
        def authentication = client.createMobileIdAuthentication(status, hash)
        def result = new MidAuthenticationResponseValidator(certs.trustStore()).validate(authentication)

        then:
        result.valid
        result.errors.empty
        result.authenticationIdentity.identityCode == code
        result.authenticationIdentity.country == country
        result.authenticationIdentity.givenName == TestAccounts.GIVEN_NAME
        result.authenticationIdentity.surName == TestAccounts.SURNAME

        when: "the same answer is checked against another hash"
        def other = client.createMobileIdAuthentication(status, MidAuthenticationHashToSign.generateRandomHashOfType(MidHashType.SHA512))

        then:
        !new MidAuthenticationResponseValidator(certs.trustStore()).validate(other).valid

        where:
        phone          | code                                  || country
        OK_PHONE       | OK_CODE                               || "EE"
        LT_PHONE       | LT_CODE                               || "LT"
        RSA_PHONE      | TestCertificateProvider.RSA_ONLY_CODE || "EE"
    }

    def "the authentication and the signing certificate of a user differ"() {
        given:
        startMock(certs: certs)
        def client = client()
        def hash = MidAuthenticationHashToSign.generateRandomHashOfType(MidHashType.SHA256)

        when:
        def signing = client.createMobileIdCertificate(client.mobileIdConnector.getCertificate(
                MidCertificateRequest.newBuilder().withPhoneNumber(OK_PHONE).withNationalIdentityNumber(OK_CODE).build()))
        def session = client.mobileIdConnector.authenticate(MidAuthenticationRequest.newBuilder()
                .withPhoneNumber(OK_PHONE).withNationalIdentityNumber(OK_CODE)
                .withHashToSign(hash).withLanguage(MidLanguage.ENG).build())
        def authentication = client.createMobileIdAuthentication(
                client.sessionStatusPoller.fetchFinalAuthenticationSessionStatus(session.sessionID), hash)

        then:
        authentication.certificate != signing
    }

    def "the #persona account ends a signing session as #exception.simpleName"() {
        given:
        startMock()
        def client = client()

        when:
        def session = client.mobileIdConnector.sign(MidSignatureRequest.newBuilder()
                .withPhoneNumber(persona.onMock.phoneNumber).withNationalIdentityNumber(persona.onMock.nationalIdentityNumber)
                .withHashToSign(MidHashToSign.newBuilder().withDataToHash("x".bytes).withHashType(MidHashType.SHA256).build())
                .withLanguage(MidLanguage.ENG).build())
        client.sessionStatusPoller.fetchFinalSignatureSessionStatus(session.sessionID)

        then:
        thrown(exception)

        where:
        persona                         || exception
        Persona.NOT_MID_CLIENT          || MidNotMidClientException
        Persona.DELIVERY_ERROR          || MidDeliveryException
        Persona.USER_CANCELLED          || MidUserCancellationException
        Persona.SIGNATURE_HASH_MISMATCH || MidInvalidUserConfigurationException
        Persona.SIM_ERROR               || MidDeliveryException
        Persona.PHONE_ABSENT            || MidPhoneNotAvailableException
        Persona.TIMEOUT                 || MidSessionTimeoutException
        Persona.MISMATCHED_PAIR         || MidNotMidClientException // not an account
    }

    def "the certificate request of a user without certificates is NOT_FOUND to the client"() {
        given:
        startMock()
        def client = client()

        when:
        client.createMobileIdCertificate(client.mobileIdConnector.getCertificate(
                MidCertificateRequest.newBuilder().withPhoneNumber(phone).withNationalIdentityNumber(code).build()))

        then:
        thrown(MidNotMidClientException)

        where:
        phone                                    | code
        Persona.NOT_MID_CLIENT.onMock.phoneNumber | Persona.NOT_MID_CLIENT.onMock.nationalIdentityNumber
        NOBODY_PHONE                             | NOBODY_CODE
    }

    def "an unknown session is MidSessionNotFoundException and a wrong relying party MidUnauthorizedException"() {
        given:
        startMock()

        when:
        client().mobileIdConnector.getSignatureSessionStatus(new MidSessionStatusRequest(UUID.randomUUID().toString(), 1))

        then:
        thrown(MidSessionNotFoundException)

        when:
        client("11111111-1111-1111-1111-111111111111").mobileIdConnector.getCertificate(
                MidCertificateRequest.newBuilder().withPhoneNumber(OK_PHONE).withNationalIdentityNumber(OK_CODE).build())

        then:
        thrown(MidUnauthorizedException)
    }

    static final String RSA_PHONE = TestCertificateProvider.RSA_ONLY_PHONE
    static final String LT_PHONE = Persona.EIDQ_2021E_LT.onMock.phoneNumber
    static final String LT_CODE = Persona.EIDQ_2021E_LT.onMock.nationalIdentityNumber
    /** Well-formed and no account of the mock: an Estonian number outside the accounts' range. */
    static final String NOBODY_PHONE = "+37200900099"
    static final String NOBODY_CODE = "30001010990"

    private MidClient client(String relyingPartyUuid = MockConfig.DEMO_RP_UUID) {
        MidClient.newBuilder()
                .withHostUrl("http://localhost:${port}${BASE}")
                .withRelyingPartyUUID(relyingPartyUuid)
                .withRelyingPartyName(MockConfig.DEMO_RP_NAME)
                .withTrustStore(certs.trustStore()) // the client insists on a trust source, also for plain HTTP
                .withLongPollingTimeoutSeconds(5)
                .build()
    }

    /** Verification independent of the mock's signer: the JDK's own algorithms over the submitted hash. */
    private static boolean verifies(X509Certificate certificate, MidHashToSign hash, byte[] value) {
        def rsa = certificate.publicKey.algorithm == "RSA"
        def signature = Signature.getInstance(rsa ? "NONEwithRSA" : "NONEwithECDSAinP1363Format")
        signature.initVerify(certificate.publicKey)
        signature.update(rsa ? [*hash.hashType.digestInfoPrefix, *hash.hash] as byte[] : hash.hash)
        signature.verify(value)
    }
}
