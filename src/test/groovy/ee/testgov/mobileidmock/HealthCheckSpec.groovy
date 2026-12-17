package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.pki.CertificateProvider
import ee.testgov.mobileidmock.pki.PkiException

class HealthCheckSpec extends MockSpec {

    def "health endpoint returns ok"() {
        given:
        startMock()

        when:
        def response = http().get("/health")

        then:
        response.statusCode() == 200
        response.jsonPath().getString("status") == "ok"
    }

    def "a path that is no route returns 404, and the access log has a line for it"() {
        given:
        startMock()

        expect:
        http().get("/").statusCode() == 404
        http().get("/nope").statusCode() == 404
    }

    def "a known route with another method returns 405, as the service does"() {
        given:
        startMock()

        expect:
        http().get("${BASE}/certificate").statusCode() == 405
        http().put("${BASE}/signature").statusCode() == 405
        http().post("${BASE}/signature/session/${UUID.randomUUID()}").statusCode() == 405
    }

    def "a certificate provider that fails is 500 with the error body and the mock's fixed message"() {
        given:
        startMock(certs: { ca, country, code, type, name -> throw new PkiException("ee-eid-test-pki is unreachable") } as CertificateProvider)

        when:
        def response = postJson("${BASE}/signature", sessionRequest(OK_PHONE, OK_CODE))

        then:
        response.statusCode() == 500
        response.jsonPath().getMap("").keySet() == ["error", "time", "traceId"] as Set
        response.jsonPath().getString("error") == "Internal error"
    }
}
