package ee.testgov.mobileidmock.demo

import ee.testgov.mobileidmock.pki.LeafType
import ee.testgov.mobileidmock.pki.PersonName
import ee.testgov.mobileidmock.pki.TestCertificateProvider
import spock.lang.Specification

/** What the comparison tells apart, on answers made up for the purpose. */
class ComparisonSpec extends Specification {

    static final String BODY = '{"state":"COMPLETE","result":"OK","time":"{time}"}'

    def "a parsed fixture: #answer is #verdict"() {
        given:
        Map fixture = [form: Fixtures.PARSED, exchanges: [exchange(Template.JSON.readValue(BODY, LinkedHashMap), null)]]

        expect:
        Comparison.differences(fixture, [exchange(answer, ["content-type": ["text/html"]])], false).empty == same

        where:
        answer                                                             || same
        BODY                                                               || true
        '{ "state" : "COMPLETE",\n "result" : "OK", "time" : "{time}" }'   || true   // whitespace is not in a tree
        '{"result":"OK","state":"COMPLETE","time":"{time}"}'               || false  // order
        '{"state":"COMPLETE","result":"OK","cert":null,"time":"{time}"}'   || false  // null is not absent
        '{"state":"COMPLETE","time":"{time}"}'                             || false  // absent
        '{"state":"COMPLETE","result":"ok","time":"{time}"}'               || false  // a value
        '{"state":"COMPLETE","result":"OK","time":"2026-11-23 23:47:45"}'  || false  // a time that is not in the form of {time}
        verdict = same ? "the fixture's" : "a difference"
    }

    def "a raw fixture: #answer with #headers is #verdict"() {
        given:
        Map fixture = [form: Fixtures.RAW, exchanges: [exchange(BODY, ["content-type": ["application/json"], "date": [Template.HTTP_DATE], "server": ["a"]])]]

        expect:
        Comparison.differences(fixture, [exchange(answer, headers)], false).empty == same

        where:
        answer                                                | headers                                     || same
        BODY                                                  | ["content-type": ["application/json"]]      || true   // only content-type is compared
        '{"state":"COMPLETE","result":"OK", "time":"{time}"}' | ["content-type": ["application/json"]]      || false  // one space
        BODY + "\n"                                           | ["content-type": ["application/json"]]      || false
        BODY                                                  | ["content-type": ["application/json;charset=utf-8"]] || false
        BODY                                                  | [:]                                         || false
        verdict = same ? "the fixture's" : "a difference"
    }

    def "a status, a signature fact and a certificate where there was none are differences"() {
        given:
        Map fixture = [form: Fixtures.PARSED, exchanges: [exchange(BODY, null) + [facts: [signature: [bytes: 64, scheme: Crypto.ECDSA]]]]]

        expect:
        Comparison.differences(fixture, [exchange(BODY, null) + [facts: [signature: [bytes: 64, scheme: Crypto.ECDSA]]]], false) == []
        Comparison.differences(fixture, [exchange(BODY, null) + [facts: [signature: [bytes: 256, scheme: Crypto.RSA]]]], false).size() == 1
        Comparison.differences(fixture, [exchange(BODY, null)], false).size() == 1
        Comparison.differences(fixture, [exchange(BODY, null, 404) + [facts: [signature: [bytes: 64, scheme: Crypto.ECDSA]]]], false).size() == 1
        Comparison.differences(fixture, [], false).size() == 1
    }

    def "reducing an answer replaces the values and leaves every other byte"() {
        given:
        def who = Persona.EIDQ_2021E.onMock
        String raw = '{ "sessionID":"0f4c1bd2-8a57-4d0e-9a53-6c1d2f3e4a5b" ,\r\n\t"time" : "2026-11-23T23:47:45","traceId":"6b04b481c507e6ad4c10e4460bc6fb7b",' +
                '"error":"no ' + who.phoneNumber + ' / ' + who.nationalIdentityNumber + '", "extra":null}'

        expect:
        Template.reduce(raw, who).body == '{ "sessionID":"{sessionID}" ,\r\n\t"time" : "{time}","traceId":"{traceId}",' +
                '"error":"no {phoneNumber} / {nationalIdentityNumber}", "extra":null}'

        and: "a time, a trace id or a session id that does not have the form of its placeholder stays"
        Template.reduce('{"traceId":"6B04B481C507E6AD4C10E4460BC6FB7B","time":"2026-11-23 23:47:45","sessionID":"1"}', who).body ==
                '{"traceId":"6B04B481C507E6AD4C10E4460BC6FB7B","time":"2026-11-23 23:47:45","sessionID":"1"}'
    }

    def "a value is replaced where it stands, also when the same text stands elsewhere or is written with escapes"() {
        given:
        def who = Persona.EIDQ_2021E.onMock
        String cert = new TestCertificateProvider().forIdentity("EE", who.nationalIdentityNumber, LeafType.SIGN, new PersonName("A", "B")).certificateBase64()
        String signature = Base64.encoder.encodeToString((1..64).collect { it as byte } as byte[])
        assert cert.contains("/") && signature.contains("/")

        when: "the trace id is also the value of another member, and the Base64 has its solidi escaped"
        def reduced = Template.reduce('{"õ\\"":"6b04b481c507e6ad4c10e4460bc6fb7b","traceId":"6b04b481c507e6ad4c10e4460bc6fb7b",\n "signature" : {"algorithm":"x", "value" :"' +
                signature.replace("/", "\\/") + '"},"cert":"' + cert.replace("/", "\\/") + '","inner":{"cert":"kept","time":"2026-11-23T23:47:45"}}', who)

        then:
        reduced.body == '{"õ\\"":"6b04b481c507e6ad4c10e4460bc6fb7b","traceId":"{traceId}",\n "signature" : {"algorithm":"x", "value" :"{signature}"},' +
                '"cert":"{certificate}","inner":{"cert":"kept","time":"2026-11-23T23:47:45"}}'
        reduced.certificate != null
        reduced.signature.length == 64
        reduced.escaped as Set == ["cert", "signature.value"] as Set
    }

    def "a cert or a signature value that cannot be read is never kept as it is: #body"() {
        expect:
        Template.reduce(body, Persona.EIDQ_2021E.onMock).body == reduced

        where:
        body                                                                       || reduced
        '{"cert":"bm90IGEgY2VydGlmaWNhdGU="}'                                      || '{"cert":"{notACertificate}"}'
        '{"cert":"not Base64 at all"}'                                             || '{"cert":"{notACertificate}"}'
        '{"cert":""}'                                                              || '{"cert":"{notACertificate}"}'
        '{"signature":{"value":"***"},"result":"OK"}'                              || '{"signature":{"value":"{notASignature}"},"result":"OK"}'
        '{"signature":{"value":"AAEC","algorithm":"x"},"cert":"-----BEGIN-----"}' || '{"signature":{"value":"{signature}","algorithm":"x"},"cert":"{notACertificate}"}'
    }

    def "the user's numbers are taken out in every form a request can carry them in"() {
        given:
        def who = Persona.EIDQ_2021E.onDemo

        expect:
        Template.reduce('{"error":"' + who.phoneNumber + ' ' + who.phoneNumber.substring(1) + ' ' + who.nationalIdentityNumber + ' ' +
                who.nationalIdentityNumber.substring(0, 10) + '"}', who).body ==
                '{"error":"{phoneNumber} {phoneNumberWithoutPlus} {nationalIdentityNumber} {nationalIdentityNumberTenDigits}"}'
        Template.reduce('no JSON: ' + who.phoneNumber.substring(1) + '/' + who.nationalIdentityNumber.substring(0, 10), who).body ==
                'no JSON: {phoneNumberWithoutPlus}/{nationalIdentityNumberTenDigits}'
    }

    def "a request is expanded for the user it is about, and headers lose the date, the cookie and what is not known"() {
        given:
        def who = Persona.EIDQ_2021E.onDemo

        expect:
        Template.expand(DemoCase.USER + [other: Template.PHONE_NUMBER_WITHOUT_PLUS + "/" + Template.NATIONAL_IDENTITY_NUMBER_TEN_DIGITS], who) ==
                DemoCase.RP + [phoneNumber: who.phoneNumber, nationalIdentityNumber: who.nationalIdentityNumber,
                               other      : who.phoneNumber.substring(1) + "/" + who.nationalIdentityNumber.substring(0, 10)]
        Template.reduceHeaders(["Date": ["Mon, 23 Nov 2026 21:47:45 GMT"], "Set-Cookie": ["a=b", "c=d"], "Content-Type": ["application/json"]]) ==
                ["content-type": ["application/json"], "date": [Template.HTTP_DATE], "set-cookie": [Template.COOKIE, Template.COOKIE]]

        and: "of a header that is not known to be harmless only the name is kept"
        Template.reduceHeaders(["X-Session-Token": ["c2VjcmV0"], "Authorization": ["Bearer abc"], "Date": ["tomorrow"], "Allow": ["POST"], "Server": ["a"]]) ==
                ["allow": ["POST"], "authorization": [Template.HEADER_VALUE], "date": [Template.HEADER_VALUE], "server": ["a"], "x-session-token": [Template.HEADER_VALUE]]
    }

    private static Map exchange(Object body, Map headers, int status = 200) {
        [request: [method: "GET", path: "/x"], response: [status: status, body: body] + (headers == null ? [:] : [headers: headers])]
    }
}
