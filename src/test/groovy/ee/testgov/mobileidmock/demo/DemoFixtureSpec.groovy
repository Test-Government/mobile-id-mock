package ee.testgov.mobileidmock.demo

import ee.testgov.mobileidmock.MockSpec
import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.LeafType
import ee.testgov.mobileidmock.pki.PersonName
import ee.testgov.mobileidmock.pki.TestCertificateProvider
import ee.testgov.mobileidmock.session.SessionService

import spock.lang.TempDir

import java.nio.file.Files
import java.nio.file.Path

/**
 * The mock against SK's DEMO, offline: every case is replayed against the mock with the mock's own
 * account, and its answers, reduced to the placeholders of the fixture, must be DEMO's
 * ({@link Comparison}). {@code ./gradlew demoSync} keeps the fixtures honest.
 */
class DemoFixtureSpec extends MockSpec {

    @TempDir
    Path directory

    def "every case has a fixture and every fixture a case, of the DEMO version the mock reports"() {
        expect:
        Files.list(Fixtures.DIRECTORY).withCloseable { it.collect { it.fileName.toString() - ".json" }.sort() } == DemoCase.all()*.name.sort()
        Fixtures.read("version").exchanges[0].response.body.strip() ==
                Files.readString(Path.of("src", "main", "resources", "demo-version.txt")).strip()
    }

    def "the fixture of #demoCase.name holds an answer and no user"() {
        given:
        String text = Files.readString(Fixtures.DIRECTORY.resolve("${demoCase.name}.json"))
        Map fixture = Fixtures.read(demoCase.name)

        expect: "a form the comparison knows, and the requests as the case writes them"
        fixture.form == Fixtures.RAW
        fixture.exchanges.every { it.response.body instanceof String && it.response.headers["content-type"] }
        fixture.exchanges*.request == Template.JSON.readValue(Template.JSON.writeValueAsString(
                demoCase.steps.collect { [method: it.method, path: it.path] + (it.body == null ? [:] : [body: it.body]) }), List)

        and: "none of SK's test numbers, with or without the plus sign or the last digit, and nothing as long as a certificate or a signature in Base64"
        Hygiene.violations(text) == []

        where:
        demoCase << DemoCase.all()
    }

    def "the mock answers #demoCase.name as DEMO did"() {
        given:
        Map fixture = Fixtures.read(demoCase.name)
        startMock(certs: TestCertificateProvider.forFixture(fixture))
        def runner = new CaseRunner("http://localhost:${port}${BASE}", demoCase.maxRequests(), 0)

        expect:
        Comparison.differences(fixture, runner.run(demoCase, demoCase.persona.onMock), false) == []

        where:
        demoCase << DemoCase.all().findAll { !it.measurement }
    }

    def "a harvest of #demoCase.name writes a raw fixture, and the same service answers it byte for byte"() {
        given: "the mock in DEMO's place: the harvest's own path, without DEMO"
        String name = demoCase.name
        def who = demoCase.persona.onMock
        startMock(certs: new TestCertificateProvider())
        def runner = new CaseRunner("http://localhost:${port}${BASE}", 2 * demoCase.maxRequests(), 0)

        when:
        Fixtures.writeAll([(name): runner.run(demoCase, who)], "2026-01-01", "none", runner.persons, directory)
        String text = Files.readString(directory.resolve("${name}.json"))
        Map fixture = Fixtures.read(name, directory)

        then: "bodies as text, headers, and nothing of the user or the moment"
        fixture.form == Fixtures.RAW
        fixture.exchanges*.response*.body.every { it instanceof String }
        fixture.exchanges.last().response.headers["content-type"] == [name == "version" ? "text/plain;charset=UTF-8" : "application/json"]
        fixture.exchanges.last().response.headers["date"] == [Template.HTTP_DATE]
        ![who.phoneNumber.substring(1), who.nationalIdentityNumber.substring(0, 10)].any { text.contains(it) }
        !(text =~ /[A-Za-z0-9+\/]{100,}/).any { String found -> found =~ /[A-Z]/ }
        !text.contains(TestAccounts.GIVEN_NAME) && !text.contains(TestAccounts.SURNAME)

        and:
        Comparison.differences(fixture, runner.run(demoCase, who), true) == []

        where: "every case, the one that measures the long poll included"
        demoCase << DemoCase.all()
    }

    def "a harvest whose reduced answers still hold #what writes nothing at all"() {
        given: "two cases answered by the mock, and in one answer of the second something a reduction did not take out"
        startMock(certs: new TestCertificateProvider())
        def run = { String name ->
            def demoCase = DemoCase.all().find { it.name == name }
            new CaseRunner("http://localhost:${port}${BASE}", demoCase.maxRequests(), 0).run(demoCase, demoCase.persona.onMock)
        }
        Map<String, List<Map>> answers = ["certificate-not-mid-client": run("certificate-not-mid-client"), "signature-user-cancelled": run("signature-user-cancelled")]
        answers["signature-user-cancelled"].last().response.body = left
        Files.writeString(directory.resolve("signature-user-cancelled.json"), "as it was")

        when:
        Fixtures.writeAll(answers, "2026-01-01", "none", persons, directory)

        then: "the refusal names the case and the rule, and not what was found"
        def e = thrown(Hygiene.Refused)
        e.message.contains("signature-user-cancelled: ")
        !e.message.contains("certificate-not-mid-client")
        !e.message.contains(left)

        and: "no file was written, and the one that was there is as it was"
        Files.list(directory).withCloseable { it.collect { it.fileName.toString() } } == ["signature-user-cancelled.json"]
        Files.readString(directory.resolve("signature-user-cancelled.json")) == "as it was"

        where:
        what                                   | persons            | left
        "a phone number of SK's without plus"  | []                 | '{"error":"' + Persona.TIMEOUT.onDemo.phoneNumber.substring(1) + '"}'
        "ten digits of an SK identity number"  | []                 | '{"error":"' + Persona.SIM_ERROR.onDemo.nationalIdentityNumber.substring(0, 10) + '"}'
        "an SK number of another persona"      | []                 | '{"error":"' + Persona.RSA_ONLY.onDemo.nationalIdentityNumber + '"}'
        "a certificate"                        | []                 | '{"other":"' + new TestCertificateProvider().forIdentity("EE", "30001010015", LeafType.SIGN, new PersonName("A", "B")).certificateBase64() + '"}'
        "a certificate with escaped solidi"    | []                 | '{"other":"' + new TestCertificateProvider().forIdentity("EE", "30001010015", LeafType.SIGN, new PersonName("A", "B")).certificateBase64().replace("/", "\\/") + '"}'
        "a PEM block"                          | []                 | '-----BEGIN CERTIFICATE-----'
        "a name from a certificate"            | ["O'CONNEŽ-ŠUSLIK"] | '{"error":"no user O\'CONNEŽ-ŠUSLIK"}'
        "a short name in a common name"        | ["ÄNN"]            | '{"cn":"TESTNUMBER,ÄNN"}'
    }

    def "a short name counts only where a name can stand"() {
        expect:
        Hygiene.violations('{"error":"SCANNING","algorithm" : "ANN"}', ["ANN"]) == []
        Hygiene.violations('"type" : "2.5.4.42", "value" : "ANN"', ["ANN"]).size() == 1
    }

    def "DEMO's signature of #demoCase.name verified against DEMO's certificate, the way the mock's is verified"() {
        expect:
        Fixtures.read(demoCase.name).exchanges.last().facts.signature.scheme in [Crypto.ECDSA, Crypto.RSA]

        where:
        demoCase << DemoCase.all().findAll { it.signed }
    }

    def "the long-poll bounds are the ones measured on DEMO"() {
        given: "a session that was RUNNING for all of: a poll with timeoutMs=1, then one without timeoutMs"
        def polls = (Fixtures.read("long-poll-bounds").exchanges as List<Map>)[1..2]

        expect:
        polls.collect { Template.object(it.response.body as String).get("state").textValue() } == ["RUNNING", "RUNNING"]
        polls[0].elapsedMs in SessionService.MIN_TIMEOUT_MS..(SessionService.MIN_TIMEOUT_MS + 1000)
        polls[1].elapsedMs in SessionService.DEFAULT_TIMEOUT_MS..(SessionService.DEFAULT_TIMEOUT_MS + 1500)
    }
}
