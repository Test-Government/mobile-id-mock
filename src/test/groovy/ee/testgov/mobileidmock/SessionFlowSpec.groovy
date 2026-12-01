package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.pki.TestCertificateProvider

import java.time.Duration

/** The answers as JSON, field by field, and the long poll. The bytes are WireFormatSpec's. */
class SessionFlowSpec extends MockSpec {

    def "certificate answer: result, cert, time and traceId"() {
        given:
        startMock(certs: new TestCertificateProvider())

        when:
        def json = postJson("${BASE}/certificate", sessionRequest(OK_PHONE, OK_CODE).subMap(
                ["relyingPartyUUID", "relyingPartyName", "phoneNumber", "nationalIdentityNumber"])).jsonPath()

        then:
        json.getString("result") == "OK"
        Base64.decoder.decode(json.getString("cert")).length > 0
        json.getString("time") ==~ /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/
        json.getString("traceId") ==~ /[0-9a-f]{32}/
    }

    def "a completed #flow session: state, result, signature#certNote, time and traceId"() {
        given:
        startMock(certs: new TestCertificateProvider())

        when:
        def init = postJson("${BASE}/${flow}", sessionRequest(OK_PHONE, OK_CODE))
        def status = http().get("${BASE}/${flow}/session/${init.jsonPath().getString("sessionID")}").jsonPath()

        then:
        init.statusCode() == 200
        init.jsonPath().getMap("").keySet() == ["sessionID"] as Set
        status.getString("state") == "COMPLETE"
        status.getString("result") == "OK"
        Base64.decoder.decode(status.getString("signature.value")).length == 64 // r || s of P-256
        status.getString("signature.algorithm") == "SHA256WithECEncryption"
        (status.getString("cert") != null) == hasCert
        status.getString("time") ==~ /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/
        status.getString("traceId") ==~ /[0-9a-f]{32}/

        where:
        flow             || hasCert | certNote
        "signature"      || false   | ""
        "authentication" || true    | " and cert"
    }

    def "a failed session carries the result and neither signature nor cert"() {
        given:
        startMock()

        when:
        def sessionId = postJson("${BASE}/authentication", sessionRequest(CANCEL_PHONE, CANCEL_CODE)).jsonPath().getString("sessionID")
        def status = http().get("${BASE}/authentication/session/${sessionId}").jsonPath()

        then:
        status.getMap("").keySet() == ["state", "result", "time", "traceId"] as Set
        status.getString("result") == "USER_CANCELLED"
    }

    def "the long poll answers RUNNING after timeoutMs and COMPLETE at the moment the session completes"() {
        given:
        startMock(delay: Duration.ofMillis(1800))
        def beforeCreation = System.nanoTime()
        def sessionId = postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE)).jsonPath().getString("sessionID")

        when: "the first poll is shorter than the delay"
        def started = System.nanoTime()
        def first = http().get("${BASE}/signature/session/${sessionId}?timeoutMs=1000").jsonPath()
        def firstMs = (System.nanoTime() - started) / 1_000_000

        then:
        first.getMap("").keySet() == ["state", "time", "traceId"] as Set
        first.getString("state") == "RUNNING"
        firstMs >= 1000

        when: "the second would wait 30 s but the session completes 0.8 s into it"
        def second = http().get("${BASE}/signature/session/${sessionId}?timeoutMs=30000").jsonPath()
        def afterCompletion = System.nanoTime()

        then: "not before the delay has passed since the session was created, and without waiting out the poll"
        second.getString("state") == "COMPLETE"
        (afterCompletion - beforeCreation) / 1_000_000 >= 1800
        (afterCompletion - started) / 1_000_000 < 5000
    }

    def "a session is found only under its own flow, an unknown one nowhere"() {
        given:
        startMock()
        def sessionId = postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE)).jsonPath().getString("sessionID")

        expect:
        http().get("${BASE}/signature/session/${sessionId}").statusCode() == 200

        when:
        def other = http().get("${BASE}/authentication/session/${sessionId}")

        then:
        other.statusCode() == 404
        other.jsonPath().getString("error") == "Session does not exist"
        http().get("${BASE}/signature/session/${UUID.randomUUID()}").statusCode() == 404
    }
}
