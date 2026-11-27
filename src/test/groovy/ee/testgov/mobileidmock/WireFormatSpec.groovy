package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.demo.Persona
import ee.testgov.mobileidmock.demo.Template
import ee.testgov.mobileidmock.outcome.EndResult
import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.CertificateProvider
import ee.testgov.mobileidmock.pki.PkiException
import ee.testgov.mobileidmock.pki.TestCertificateProvider

import java.nio.file.Files
import java.nio.file.Path
import java.time.Duration

/**
 * The bytes and the headers of every answer the mock makes: the members that are there, their order, no
 * null, no whitespace, the content type, and no header beyond {@code Date}, {@code Content-Type} and
 * {@code Content-Length} (and {@code Allow} with a 405). Values that differ from call to call are named by the placeholders
 * of {@link Template}; everything else is literal.
 */
class WireFormatSpec extends MockSpec {

    static final Persona.Identity OK = Persona.EIDQ_2021E.onMock
    static final Persona.Identity CANCEL = Persona.USER_CANCELLED.onMock
    static final Map USER = [relyingPartyUUID: "00000000-0000-0000-0000-000000000000", relyingPartyName: "DEMO"]

    static final String ERROR = '{"error":"%s","time":"{time}","traceId":"{traceId}"}'

    /** A JSON answer has these headers and no others, and its length is the length of its bytes. */
    static boolean jsonHeaders(response, List<String> more = []) {
        assert response.headers()*.name as Set == (["Date", "Content-Type", "Content-Length"] + more) as Set
        assert response.header("Content-Type") == "application/json"
        assert response.header("Content-Length") == response.asByteArray().length.toString()
        true
    }

    def "health"() {
        given:
        startMock()

        when:
        def response = http().get("/health")

        then:
        response.asString() == '{"status":"ok"}'
        jsonHeaders(response)
    }

    def "version"() {
        given:
        startMock()

        when:
        def response = http().get("${BASE}/version")

        then:
        response.asByteArray() == Files.readString(Path.of("src", "main", "resources", "demo-version.txt")).strip().getBytes("UTF-8")
        response.header("Content-Type") == "text/plain;charset=utf-8"
        response.headers()*.name as Set == ["Date", "Content-Type", "Content-Length"] as Set
    }

    def "certificate of #who.phoneNumber"() {
        given:
        startMock(certs: new TestCertificateProvider())

        when:
        def response = postJson("${BASE}/certificate", USER + [phoneNumber: who.phoneNumber, nationalIdentityNumber: who.nationalIdentityNumber])

        then:
        Template.reduce(response.asString(), who).body == body
        jsonHeaders(response)

        where:
        who                            || body
        OK                             || '{"result":"OK","cert":"{certificate}","time":"{time}","traceId":"{traceId}"}'
        Persona.NOT_MID_CLIENT.onMock  || '{"result":"NOT_FOUND","time":"{time}","traceId":"{traceId}"}'
        Persona.MISMATCHED_PAIR.onMock || '{"result":"NOT_FOUND","time":"{time}","traceId":"{traceId}"}'
    }

    def "#flow session of account #account.label, which ends as #account.endResult: init and status"() {
        given:
        startMock(certs: new TestCertificateProvider())
        def who = new Persona.Identity(phoneNumber: account.phoneNumber(), nationalIdentityNumber: account.nationalIdentityNumber())
        String key = who.nationalIdentityNumber == TestCertificateProvider.RSA_ONLY_CODE ? "RSA" : "EC"

        when:
        def init = postJson("${BASE}/${flow}", sessionRequest(who.phoneNumber, who.nationalIdentityNumber))
        def status = http().get("${BASE}/${flow}/session/${init.jsonPath().getString("sessionID")}")

        then:
        Template.reduce(init.asString(), who).body == '{"sessionID":"{sessionID}"}'
        jsonHeaders(init)

        and: "result always; signature for OK; cert for an OK authentication; nothing else"
        Template.reduce(status.asString(), who).body == '{"state":"COMPLETE","result":"' + account.endResult() + '",' +
                (account.endResult() == EndResult.OK ? '"signature":{"algorithm":"SHA256With' + key + 'Encryption","value":"{signature}"},' : '') +
                (account.endResult() == EndResult.OK && flow == "authentication" ? '"cert":"{certificate}",' : '') +
                '"time":"{time}","traceId":"{traceId}"}'
        jsonHeaders(status)

        where: "every account, so every session result, in both flows"
        [flow, account] << [["signature", "authentication"], new TestAccounts().all()].combinations()
    }

    def "a session of a pair that is not an account ends as NOT_MID_CLIENT"() {
        given:
        startMock()
        def who = Persona.MISMATCHED_PAIR.onMock

        when:
        def init = postJson("${BASE}/signature", sessionRequest(who.phoneNumber, who.nationalIdentityNumber))
        def status = http().get("${BASE}/signature/session/${init.jsonPath().getString("sessionID")}")

        then:
        Template.reduce(status.asString(), who).body == '{"state":"COMPLETE","result":"NOT_MID_CLIENT","time":"{time}","traceId":"{traceId}"}'
        jsonHeaders(status)
    }

    def "status of a running session"() {
        given:
        startMock(delay: Duration.ofSeconds(30))
        def sessionId = postJson("${BASE}/signature", sessionRequest(CANCEL.phoneNumber, CANCEL.nationalIdentityNumber)).jsonPath().getString("sessionID")

        when:
        def response = http().get("${BASE}/signature/session/${sessionId}?timeoutMs=1000")

        then:
        Template.reduce(response.asString(), CANCEL).body == '{"state":"RUNNING","time":"{time}","traceId":"{traceId}"}'
        jsonHeaders(response)
    }

    def "an error is error, time and traceId: #status for #method #path"() {
        given:
        startMock()

        when:
        def response = send == null ? http().request(method, path) : postJson(path, send)

        then:
        response.statusCode() == status
        Template.reduce(response.asString(), OK).body == String.format(ERROR, error)
        jsonHeaders(response, allow == null ? [] : ["Allow"])
        response.header("Allow") == allow

        where:
        status | method   | path                                                              | send                                                                                    || error                                     | allow
        400    | "POST"   | "${BASE}/certificate"                                             | [:]                                                                                     || "nationalIdentityNumber must not be null" | null
        400    | "GET"    | "${BASE}/signature/session/x?timeoutMs=abc"                       | null                                                                                    || "Invalid query parameter type"            | null
        401    | "POST"   | "${BASE}/signature"                                               | sessionRequest(OK.phoneNumber, OK.nationalIdentityNumber, [relyingPartyName: "OTHER"]) || "Failed to authorize user"                | null
        404    | "GET"    | "${BASE}/signature/session/00000000-0000-0000-0000-000000000000" | null                                                                                    || "Session does not exist"                  | null
        404    | "GET"    | "${BASE}/nope"                                                    | null                                                                                    || "Not found"                               | null
        404    | "POST"   | "${BASE}/nope"                                                    | [:]                                                                                     || "Not found"                               | null
        404    | "GET"    | "/"                                                               | null                                                                                    || "Not found"                               | null
        404    | "GET"    | "/MID-API/version"                                                | null                                                                                    || "Not found"                               | null
        405    | "GET"    | "${BASE}/certificate"                                             | null                                                                                    || "Method not allowed: GET"                 | "POST"
        405    | "PUT"    | "${BASE}/signature"                                               | null                                                                                    || "Method not allowed: PUT"                 | "POST"
        405    | "DELETE" | "${BASE}/authentication"                                          | null                                                                                    || "Method not allowed: DELETE"              | "POST"
        405    | "POST"   | "${BASE}/version"                                                 | [:]                                                                                     || "Method not allowed: POST"                | "GET, HEAD"
        405    | "POST"   | "${BASE}/signature/session/x"                                     | [:]                                                                                     || "Method not allowed: POST"                | "GET, HEAD"
        405    | "PATCH"  | "/health"                                                         | null                                                                                    || "Method not allowed: PATCH"               | "GET, HEAD"
    }

    def "a body that is not a JSON object with string members is 400 with the mock's own message: #body"() {
        given:
        startMock()

        when:
        def response = http().contentType("application/json").body(body).post("${BASE}/${path}")

        then:
        response.statusCode() == 400
        Template.reduce(response.asString(), OK).body == String.format(ERROR, "Malformed request body")
        jsonHeaders(response)

        where:
        [path, body] << [["certificate", "signature", "authentication"],
                         ["", "null", "[]", '"text"', "7", "not json", '{"phoneNumber":', '{"phoneNumber":"+37200900001"',
                          '{"phoneNumber":37200900001}', '{"nationalIdentityNumber":30001010015}', '{"relyingPartyName":true}',
                          '{"relyingPartyUUID":1.5}', '{"phoneNumber":["+37200900001"]}', '{"phoneNumber":{"value":"+37200900001"}}']].combinations()
    }

    def "a body larger than the server reads is 413 with the error body"() {
        given:
        startMock()

        when:
        def response = http().contentType("application/json").body('{"phoneNumber":"' + "1" * 1_100_000 + '"}').post("${BASE}/certificate")

        then:
        response.statusCode() == 413
        Template.reduce(response.asString(), OK).body == String.format(ERROR, "Content Too Large")
        jsonHeaders(response)
    }

    def "a path with a trailing slash is the path without it, and a body is read as JSON whatever its content type says"() {
        given:
        startMock()

        expect:
        http().get("${BASE}/version/").asByteArray() == http().get("${BASE}/version").asByteArray()
        Template.reduce(http().contentType(contentType).body("{}").post("${BASE}/certificate/").asString(), OK).body ==
                String.format(ERROR, "nationalIdentityNumber must not be null")

        where:
        contentType << ["application/json", "text/plain", "application/x-www-form-urlencoded"]
    }

    def "a member that is null or unknown is read like one that is absent"() {
        given:
        startMock()

        expect:
        Template.reduce(http().contentType("application/json").body(body).post("${BASE}/certificate").asString(), OK).body ==
                String.format(ERROR, "nationalIdentityNumber must not be null")

        where:
        body << ['{}', '{"nationalIdentityNumber":null}', '{"other":1,"more":{"a":[]}}']
    }

    def "a failure of the mock itself is 500 with a fixed message, whatever failed: #failure.class.simpleName"() {
        given:
        startMock(certs: { country, code, type, name -> throw failure } as CertificateProvider)

        when:
        def response = postJson("${BASE}/${path}", sessionRequest(OK.phoneNumber, OK.nationalIdentityNumber))

        then:
        response.statusCode() == 500
        Template.reduce(response.asString(), OK).body == String.format(ERROR, "Internal error")
        jsonHeaders(response)

        where:
        [path, failure] << [["certificate", "signature", "authentication"],
                            [new PkiException("ee-eid-test-pki is unreachable at http://internal-name:8082"),
                             new IllegalStateException("a secret of the mock"),
                             new IllegalArgumentException("an argument inside the mock"),
                             new NullPointerException("inside the mock"),
                             new UncheckedIOException(new IOException("disk"))]].combinations()
    }

    def "HEAD is GET without the body: #path"() {
        given:
        startMock(delay: Duration.ofSeconds(30))
        def sessionId = postJson("${BASE}/signature", sessionRequest(CANCEL.phoneNumber, CANCEL.nationalIdentityNumber)).jsonPath().getString("sessionID")
        String url = path.replace("{sessionID}", sessionId)

        when:
        def get = http().get(url)
        def head = http().head(url)

        then:
        head.statusCode() == get.statusCode()
        head.statusCode() == status
        head.asByteArray().length == 0
        head.headers()*.name as Set == ["Date", "Content-Type", "Content-Length"] as Set
        head.header("Content-Type") == get.header("Content-Type")
        head.header("Content-Length") == get.header("Content-Length")

        where:
        path                                                               || status
        "/health"                                                          || 200
        "${BASE}/version"                                                  || 200
        "${BASE}/signature/session/{sessionID}?timeoutMs=1000"             || 200
        "${BASE}/authentication/session/{sessionID}?timeoutMs=1000"        || 404
        "${BASE}/signature/session/{sessionID}?timeoutMs=abc"              || 400
        "${BASE}/nope"                                                     || 404
    }

    def "HEAD of a route that has no GET is 405 like any other method"() {
        given:
        startMock()

        when:
        def response = http().head("${BASE}/certificate")

        then:
        response.statusCode() == 405
        response.header("Allow") == "POST"
        response.header("Content-Type") == "application/json"
        response.asByteArray().length == 0
    }

    def "a string escapes the quotation mark, the reverse solidus and control characters, and nothing else"() {
        given:
        startMock()

        when:
        def response = postJson("${BASE}/signature", sessionRequest(OK.phoneNumber, OK.nationalIdentityNumber, [language: 'õ"/\\\n\u0001']))

        then:
        Template.reduce(new String(response.asByteArray(), "UTF-8"), OK).body ==
                '{"error":"Unknown language \'õ\\"/\\\\\\n\\u0001\'","time":"{time}","traceId":"{traceId}"}'
    }
}
