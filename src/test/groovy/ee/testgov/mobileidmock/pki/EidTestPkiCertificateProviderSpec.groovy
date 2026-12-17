package ee.testgov.mobileidmock.pki

import ee.testgov.mobileidmock.outcome.TestAccounts
import groovy.json.JsonSlurper
import io.javalin.Javalin
import spock.lang.Specification

import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * The provider against a stand-in for ee-eid-test-pki's management API that behaves as that API does: a
 * leaf is issued anew on every issue call (201, never "already there"), a leaf or a CA it does not have
 * is 404, and it keeps one leaf per CA, country, code and type.
 */
class EidTestPkiCertificateProviderSpec extends Specification {

    static final PersonName NAME = new PersonName(TestAccounts.GIVEN_NAME, TestAccounts.SURNAME)
    static final String CA = "community-eidq2021e"
    /** A second CA of the PKI: an account can name it in place of the provider's own. */
    static final String OTHER_CA = "community-other"
    static final String CODE = "30001010015"

    Javalin pki
    /** What the PKI holds now, by country/code/type. */
    Map<String, CertAndKey> held = new ConcurrentHashMap<>()
    /** What the PKI holds under its second CA, by the same. */
    Map<String, CertAndKey> heldOther = new ConcurrentHashMap<>()
    List<Map> issueCalls = new CopyOnWriteArrayList<>()
    List<String> fetches = new CopyOnWriteArrayList<>()
    /** Makes every answer of the PKI this slow. */
    long delayMs = 0
    /** The provider's requests as it reported them: operation and outcome. */
    List<List<String>> measured = new CopyOnWriteArrayList<>()

    def cleanup() { pki?.stop() }

    private void issueAtPki(String country, String code, List<String> types, Map<String, CertAndKey> under = held) {
        types.each { under["${country}/${code}/${it}".toString()] = TestCerts.selfSigned(country, code, NAME) }
    }

    private Map<String, CertAndKey> heldUnder(String ca) { ca == CA ? held : ca == OTHER_CA ? heldOther : null }

    private EidTestPkiCertificateProvider provider(String ca = CA, Duration timeout = Duration.ofSeconds(5)) {
        pki = Javalin.create {
            it.startup.showJavalinBanner = false
            it.routes.post("/cas/{ca}/leaves") { ctx ->
                Thread.sleep(delayMs)
                if (heldUnder(ctx.pathParam("ca")) == null) {
                    ctx.status(404).result('{"error":"no such issuing CA: ' + ctx.pathParam("ca") + '","status":404}')
                    return
                }
                Map body = new JsonSlurper().parseText(ctx.body()) as Map
                issueCalls << [path: ctx.path() + "?" + ctx.queryString(), body: body]
                issueAtPki(ctx.queryParam("country"), body.code as String, body.type == "both" ? ["auth", "sign"] : [body.type as String],
                        heldUnder(ctx.pathParam("ca")))
                ctx.status(201).result('{"issued":[]}')
            }
            it.routes.get("/cas/{ca}/leaves/{code}/{type}.p12") { ctx ->
                Thread.sleep(delayMs)
                fetches << (ctx.path() + "?" + ctx.queryString()).toString()
                def leaf = heldUnder(ctx.pathParam("ca"))?.get("${ctx.queryParam("country")}/${ctx.pathParam("code")}/${ctx.pathParam("type")}".toString())
                if (leaf == null) {
                    ctx.status(404).result('{"error":"no such leaf; issue it first","status":404}')
                } else {
                    ctx.result(TestCerts.toPkcs12(leaf, ctx.queryParam("password")))
                }
            }
        }.start(0)
        new EidTestPkiCertificateProvider("http://localhost:${pki.port()}/", ca, timeout,
                { String operation, String outcome, long nanos -> measured << [operation, outcome] } as PkiRequests)
    }

    def "every request to the PKI is measured with what it was and how it ended"() {
        given:
        def provider = provider()

        when: "a leaf the PKI does not have yet"
        provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then: "404 to the fetch is an answer the mock goes on with"
        measured == [["fetch", "success"], ["issue", "success"], ["fetch", "success"]]

        when: "a leaf the mock holds"
        provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then:
        measured.size() == 3
    }

    def "a request the PKI does not answer in time is measured as a timeout, a refusal as an error"() {
        given:
        def slow = provider(CA, Duration.ofMillis(300))
        delayMs = 2000

        when:
        slow.forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then:
        thrown(PkiException)
        measured == [["fetch", "timeout"]]

        when: "a CA the PKI does not have: the fetch is 404, the issue is refused"
        pki.stop()
        measured.clear()
        delayMs = 0
        provider("no-such-ca").forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then:
        thrown(PkiException)
        measured == [["fetch", "success"], ["issue", "error"]]
    }

    def "a leaf the PKI has is fetched and nothing is issued"() {
        given:
        def provider = provider()
        issueAtPki("EE", CODE, ["auth", "sign"])

        when:
        def sign = provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)
        def auth = provider.forIdentity("EE", CODE, LeafType.AUTH, NAME)

        then:
        issueCalls.empty
        sign.certificate() == held["EE/${CODE}/sign".toString()].certificate()
        auth.certificate() == held["EE/${CODE}/auth".toString()].certificate()
        sign.privateKey() != null
        fetches == ["/cas/${CA}/leaves/${CODE}/sign.p12?password=test&country=EE".toString(),
                    "/cas/${CA}/leaves/${CODE}/auth.p12?password=test&country=EE".toString()]
    }

    def "an identity the PKI does not have is issued once, both leaves in one call, and the mock serves what the PKI holds"() {
        given:
        def provider = provider()

        when: "the signing leaf first, then the authentication leaf, each twice"
        def sign = provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)
        def auth = provider.forIdentity("EE", CODE, LeafType.AUTH, NAME)
        def signAgain = provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)
        def authAgain = provider.forIdentity("EE", CODE, LeafType.AUTH, NAME)

        then: "one issue call, with the name intact, non-ASCII characters included"
        issueCalls == [[path: "/cas/${CA}/leaves?country=EE".toString(),
                        body: [code: CODE, surname: TestAccounts.SURNAME, given: TestAccounts.GIVEN_NAME, type: "both"]]]

        and: "the second leaf type did not replace the certificates of the first"
        sign.certificate() == held["EE/${CODE}/sign".toString()].certificate()
        auth.certificate() == held["EE/${CODE}/auth".toString()].certificate()
        signAgain.is(sign)
        authAgain.is(auth)

        and: "a leaf is fetched until the mock has it and never after: 404, then the issued one, then the other type"
        fetches*.replaceAll(/.*\/(\w+)\.p12.*/, '$1') == ["sign", "sign", "auth"]
    }

    def "the same code is another identity under another CA: a leaf of each, issued and kept apart"() {
        given:
        def provider = provider()

        when:
        def own = provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)
        def other = provider.forIdentity(OTHER_CA, "EE", CODE, LeafType.SIGN, NAME)
        def named = provider.forIdentity(CA, "EE", CODE, LeafType.SIGN, NAME)

        then:
        issueCalls*.path == ["/cas/${CA}/leaves?country=EE".toString(), "/cas/${OTHER_CA}/leaves?country=EE".toString()]
        own.certificate() == held["EE/${CODE}/sign".toString()].certificate()
        other.certificate() == heldOther["EE/${CODE}/sign".toString()].certificate()
        own.certificate() != other.certificate()

        and: "the provider's own CA by its name is the provider's own CA"
        named.is(own)

        when: "each is asked for again"
        fetches.clear()

        then:
        provider.forIdentity(OTHER_CA, "EE", CODE, LeafType.SIGN, NAME).is(other)
        provider.forIdentity("EE", CODE, LeafType.SIGN, NAME).is(own)
        fetches == []
    }

    def "a CA a caller names that the PKI does not have is refused by its name, and the provider's own still issues"() {
        given:
        def provider = provider()

        when:
        provider.forIdentity("no-such-ca", "EE", CODE, LeafType.SIGN, NAME)

        then:
        def e = thrown(PkiException)
        e.message == "ee-eid-test-pki at http://localhost:${pki.port()} has no issuing CA no-such-ca"

        and:
        provider.forIdentity("EE", CODE, LeafType.SIGN, NAME).certificate() == held["EE/${CODE}/sign".toString()].certificate()
    }

    def "the same code is another identity in another country"() {
        given:
        def provider = provider()

        when:
        def estonian = provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)
        def lithuanian = provider.forIdentity("LT", CODE, LeafType.SIGN, NAME)

        then:
        issueCalls*.path == ["/cas/${CA}/leaves?country=EE".toString(), "/cas/${CA}/leaves?country=LT".toString()]
        estonian.certificate() != lithuanian.certificate()
        lithuanian.certificate() == held["LT/${CODE}/sign".toString()].certificate()
    }

    def "concurrent first uses of an identity issue it once"() {
        given:
        def provider = provider()
        delayMs = 50
        def pool = Executors.newFixedThreadPool(16)

        when:
        def results = (0..<32).collect { i ->
            def type = i % 2 ? LeafType.SIGN : LeafType.AUTH
            pool.submit({ [type, provider.forIdentity("EE", CODE, type, NAME)] } as java.util.concurrent.Callable)
        }*.get()
        pool.shutdown()

        then:
        issueCalls.size() == 1
        results.every { type, leaf -> leaf.certificate() == held["EE/${CODE}/${type.path()}".toString()].certificate() }
    }

    def "a leaf that an issue replaced at the PKI is not served from memory"() {
        given: "a PKI that has the signing leaf only, which the mock fetches"
        def provider = provider()
        issueAtPki("EE", CODE, ["sign"])
        def before = provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)

        when: "the authentication leaf is missing, so the identity is issued, both leaves"
        provider.forIdentity("EE", CODE, LeafType.AUTH, NAME)
        def after = provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then:
        issueCalls.size() == 1
        after.certificate() != before.certificate()
        after.certificate() == held["EE/${CODE}/sign".toString()].certificate()
    }

    def "a PKI without the CA is a failure that says so, and nothing of the person"() {
        when:
        provider("no-such-ca").forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then:
        def e = thrown(PkiException)
        e.message == "ee-eid-test-pki at http://localhost:${pki.port()} has no issuing CA no-such-ca"
    }

    def "a PKI that is not there is a failure that says so, at once"() {
        given: "a port nothing listens on"
        int port = new ServerSocket(0).withCloseable { it.localPort }
        def provider = new EidTestPkiCertificateProvider("http://localhost:${port}", CA, Duration.ofSeconds(5))

        when:
        provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then:
        def e = thrown(PkiException)
        e.message.startsWith("ee-eid-test-pki is unreachable at http://localhost:${port}")
        !e.message.contains(CODE)
    }

    def "a PKI that does not answer in time is a failure after the timeout, not a request that hangs"() {
        given:
        def provider = provider(CA, Duration.ofMillis(300))
        delayMs = 5000

        when:
        long started = System.nanoTime()
        provider.forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then:
        def e = thrown(PkiException)
        e.message.contains("did not answer")
        e.message.contains("within 300 ms")
        (System.nanoTime() - started).intdiv(1_000_000) < 3000
    }

    def "an answer of the PKI that is neither a leaf nor 404 is a failure with its status and nothing of what it said: #status"() {
        given: "a PKI whose refusals repeat the identity number and the name they were asked about"
        String echo = "refused for ${CODE} ${NAME.givenName()} ${NAME.surname()}\nline two"
        pki = Javalin.create {
            it.startup.showJavalinBanner = false
            it.routes.post("/cas/{ca}/leaves") { ctx -> ctx.status(500).result(echo) }
            it.routes.get("/cas/{ca}/leaves/{code}/{type}.p12") { ctx -> ctx.status(status).result(status == 200 ? "not a PKCS#12" : echo) }
        }.start(0)

        when:
        new EidTestPkiCertificateProvider("http://localhost:${pki.port()}", CA, Duration.ofSeconds(5)).forIdentity("EE", CODE, LeafType.SIGN, NAME)

        then:
        def e = thrown(PkiException)
        e.message.contains(message)
        [CODE, NAME.givenName(), NAME.surname(), "refused", "\n"].every { !e.message.contains(it) }

        where:
        status || message
        404    || "answered HTTP 500 to POST /cas/community-eidq2021e/leaves (the PKI's own log has the reason)"
        400    || "answered HTTP 400 to GET /cas/community-eidq2021e/leaves/{code}/sign.p12 (the PKI's own log has the reason)"
        200    || "a PKCS#12 that cannot be loaded"
    }
}
