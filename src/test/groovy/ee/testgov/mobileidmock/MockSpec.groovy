package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.config.MockConfig
import ee.testgov.mobileidmock.demo.Persona
import ee.testgov.mobileidmock.pki.CertificateProvider
import io.javalin.Javalin
import io.restassured.RestAssured
import io.restassured.http.ContentType
import io.restassured.response.Response
import io.restassured.specification.RequestSpecification
import spock.lang.Specification

import java.time.Duration

/**
 * Base spec: boots the mock on a random port with rest-assured helpers. {@code startMock} takes
 * optional {@code certs}, {@code delay}, {@code stopTimeout} and {@code accountsFile}; the default cert provider
 * throws (fine for flows that never fetch a certificate).
 */
abstract class MockSpec extends Specification {

    static final String BASE = MockConfig.BASE_PATH

    /** An account of the mock with the OK outcome and one whose session ends as USER_CANCELLED. */
    static final String OK_PHONE = Persona.EIDQ_2021E.onMock.phoneNumber
    static final String OK_CODE = Persona.EIDQ_2021E.onMock.nationalIdentityNumber
    static final String CANCEL_PHONE = Persona.USER_CANCELLED.onMock.phoneNumber
    static final String CANCEL_CODE = Persona.USER_CANCELLED.onMock.nationalIdentityNumber

    static final String HASH_SHA256 = Base64.encoder.encodeToString(new byte[32])

    Javalin app
    int port

    protected void startMock(Map opts = [:]) {
        CertificateProvider certs = (opts.certs ?: noCerts()) as CertificateProvider
        Duration delay = (opts.delay ?: Duration.ZERO) as Duration
        Duration stopTimeout = (opts.stopTimeout ?: Duration.ofSeconds(5)) as Duration
        def config = new MockConfig(0, "http://eid-test-pki:8082", "community-eidq2021e", Duration.ofSeconds(2),
                MockConfig.DEMO_RP_UUID, MockConfig.DEMO_RP_NAME, delay, Duration.ofMinutes(5), stopTimeout,
                (opts.accountsFile ?: "") as String)
        app = Application.create(config, certs)
        app.start(0)
        port = app.port()
    }

    def cleanup() { app?.stop() }

    protected RequestSpecification http() { RestAssured.given().port(port) }

    protected Response postJson(String path, Map body) {
        http().contentType(ContentType.JSON).body(body).post(path)
    }

    /** A complete signing/authentication request for the given user; {@code overrides} replace or (with null) remove fields. */
    protected static Map sessionRequest(String phoneNumber, String nationalIdentityNumber, Map overrides = [:]) {
        def body = [relyingPartyUUID      : MockConfig.DEMO_RP_UUID,
                    relyingPartyName      : MockConfig.DEMO_RP_NAME,
                    phoneNumber           : phoneNumber,
                    nationalIdentityNumber: nationalIdentityNumber,
                    hash                  : HASH_SHA256,
                    hashType              : "SHA256",
                    language              : "ENG"] + overrides
        body.findAll { it.value != null }
    }

    private static CertificateProvider noCerts() {
        { ca, country, code, type, name -> throw new UnsupportedOperationException("no cert provider configured") } as CertificateProvider
    }
}
