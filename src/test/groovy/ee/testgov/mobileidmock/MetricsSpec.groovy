package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.config.MockConfig
import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.CertAndKey
import ee.testgov.mobileidmock.pki.PersonName
import ee.testgov.mobileidmock.pki.TestCerts
import io.javalin.Javalin
import io.restassured.response.Response

import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * {@code GET /metrics} (README, "Metrics"): the names and labels a dashboard is written against, what
 * a label may hold, and that a scrape is not counted as traffic of the mock.
 */
class MetricsSpec extends MockSpec {

    static final List<String> BUCKETS = ["0.005", "0.01", "0.025", "0.05", "0.1", "0.25", "0.5", "1.0", "2.5", "5.0", "10.0", "30.0", "60.0", "+Inf"]

    PrintStream original = System.out
    ByteArrayOutputStream captured = new ByteArrayOutputStream()
    Javalin pki

    def setup() { System.out = new PrintStream(captured, true, "UTF-8") }

    def cleanup() {
        System.out = original
        pki?.stop()
    }

    def "a scrape is the Prometheus text format and has every name of the contract"() {
        given: "the mock with a PKI to ask, one OK signature and its status"
        startMockWithPki()
        def id = postJson("${BASE}/signature", sessionRequest(OK_PHONE, OK_CODE)).jsonPath().getString("sessionID")
        assert http().get("${BASE}/signature/session/${id}").statusCode() == 200

        when:
        def response = eventually { it.contains('uri="/mid-api/signature/session/{sessionId}"') }
        def text = response.body().asString()

        then:
        response.statusCode() == 200
        response.header("Content-Type") == "text/plain; version=0.0.4; charset=utf-8"

        and: "requests, by method, route and status, as a histogram with the buckets all mocks have"
        sample(text, 'http_server_requests_seconds_count{method="POST",status="200",uri="/mid-api/signature"}') == 1
        sample(text, 'http_server_requests_seconds_count{method="GET",status="200",uri="/mid-api/signature/session/{sessionId}"}') == 1
        text.contains('http_server_requests_seconds_sum{method="POST",status="200",uri="/mid-api/signature"}')
        BUCKETS.every { text.contains('http_server_requests_seconds_bucket{method="POST",status="200",uri="/mid-api/signature",le="' + it + '"}') }

        and: "what the mock holds"
        sample(text, "mock_sessions_live") == 1
        sample(text, "mock_sessions_evicted_total") == 0
        sample(text, "mock_status_polls_open") == 0

        and: "its requests to the PKI: the leaf was not there, was issued, and was fetched"
        sample(text, 'mock_pki_requests_seconds_count{operation="fetch",outcome="success"}') == 2
        sample(text, 'mock_pki_requests_seconds_count{operation="issue",outcome="success"}') == 1
        BUCKETS.every { text.contains('mock_pki_requests_seconds_bucket{operation="issue",outcome="success",le="' + it + '"}') }

        and: "the process and the JVM"
        sample(text, "process_cpu_seconds_total") > 0
        text.contains("\nprocess_resident_memory_bytes ")
        text.contains("\njvm_memory_used_bytes{")
        text.contains("\njvm_gc_pause_seconds_count") || text.contains("# TYPE jvm_gc_memory_allocated_bytes")
        text.contains("\njvm_threads_live_threads ")
    }

    def "a label never holds what a caller wrote: a session id is the route, a path that is no route is NOT_FOUND"() {
        given:
        startMock()
        def id = postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE)).jsonPath().getString("sessionID")
        def unknown = UUID.randomUUID().toString()
        http().get("${BASE}/signature/session/${id}")
        http().get("${BASE}/signature/session/${unknown}")
        http().get("/made-up-by-the-caller")
        http().get("${BASE}/certificate")

        when:
        def text = eventually { it.contains('status="405"') }.body().asString()

        then:
        !text.contains(id)
        !text.contains(unknown)
        !text.contains("made-up-by-the-caller")
        sample(text, 'http_server_requests_seconds_count{method="GET",status="404",uri="/mid-api/signature/session/{sessionId}"}') == 1
        sample(text, 'http_server_requests_seconds_count{method="GET",status="404",uri="NOT_FOUND"}') == 1
        sample(text, 'http_server_requests_seconds_count{method="GET",status="405",uri="NOT_FOUND"}') == 1
    }

    def "the method label is the request line's method: a method override a caller wrote is in no label"() {
        given:
        startMock()
        http().header("X-HTTP-Method-Override", "MADEUPVERB").get("/health")
        http().get("/health")

        when:
        def text = eventually { it.contains('http_server_requests_seconds_count{method="GET",status="200",uri="/health"}') }.body().asString()

        then:
        !text.contains("MADEUPVERB")
        (text =~ /method="([^"]+)"/).collect { it[1] }.toSet() == ["GET"].toSet()
    }

    def "every series of the requests to the PKI is there before the first request, at 0"() {
        given:
        startMock()

        when:
        def text = http().get("/metrics").body().asString()

        then:
        ["fetch", "issue"].every { operation ->
            ["success", "error", "timeout"].every { outcome ->
                sample(text, 'mock_pki_requests_seconds_count{operation="' + operation + '",outcome="' + outcome + '"}') == 0
            }
        }
    }

    def "a scrape is not a request of the mock: not in the request metrics and not in the access log"() {
        given:
        startMock()

        when:
        3.times { http().get("/metrics") }
        http().get("/health")
        def text = eventually { it.contains('uri="/health"') }.body().asString()

        then:
        !text.contains('uri="/metrics"')
        !captured.toString("UTF-8").contains("/metrics")
        captured.toString("UTF-8").contains("GET /health -> 200")
    }

    def "a status poll that waits is an open poll, and none is open once it is answered"() {
        given:
        startMock(delay: Duration.ofSeconds(30))
        def id = postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE)).jsonPath().getString("sessionID")
        def pool = Executors.newFixedThreadPool(2)

        when: "two polls wait their shortest time"
        def polls = (1..2).collect { pool.submit({ http().get("${BASE}/signature/session/${id}?timeoutMs=1000").statusCode() }) }

        then:
        eventually { sample(it, "mock_status_polls_open") == 2 } != null

        when:
        polls*.get()

        then:
        sample(http().get("/metrics").body().asString(), "mock_status_polls_open") == 0
        sample(http().get("/metrics").body().asString(), "mock_sessions_live") == 1

        cleanup:
        pool?.shutdownNow()
    }

    /** Scrapes until the text satisfies the condition: a request is counted after its answer is written. */
    private Response eventually(Closure<Boolean> condition) {
        long deadline = System.nanoTime() + Duration.ofSeconds(5).toNanos()
        while (true) {
            Response response = http().get("/metrics")
            if (condition(response.body().asString())) {
                return response
            }
            if (System.nanoTime() > deadline) {
                throw new AssertionError("no scrape satisfied the condition within 5 s; the last one:\n" + response.body().asString())
            }
            Thread.sleep(20)
        }
    }

    /** The value of the sample with exactly this name and these labels. */
    private static double sample(String text, String series) {
        def line = text.readLines().find { it.startsWith(series + " ") }
        assert line != null: "no sample ${series}"
        Double.parseDouble(line.substring(series.length() + 1))
    }

    /** The mock as it runs, with its own provider, and a stand-in for the PKI that issues and serves leaves. */
    private void startMockWithPki() {
        Map<String, CertAndKey> held = new ConcurrentHashMap<>()
        def name = new PersonName(TestAccounts.GIVEN_NAME, TestAccounts.SURNAME)
        pki = Javalin.create {
            it.startup.showJavalinBanner = false
            it.routes.post("/cas/{ca}/leaves") { ctx ->
                ["auth", "sign"].each { held[it] = TestCerts.selfSigned(ctx.queryParam("country"), OK_CODE, name) }
                ctx.status(201).result('{"issued":[]}')
            }
            it.routes.get("/cas/{ca}/leaves/{code}/{type}.p12") { ctx ->
                def leaf = held[ctx.pathParam("type")]
                if (leaf == null) {
                    ctx.status(404).result('{"error":"no such leaf; issue it first","status":404}')
                } else {
                    ctx.result(TestCerts.toPkcs12(leaf, ctx.queryParam("password")))
                }
            }
        }.start(0)
        def config = new MockConfig(0, "http://localhost:${pki.port()}", "community-eidq2021e", Duration.ofSeconds(5),
                MockConfig.DEMO_RP_UUID, MockConfig.DEMO_RP_NAME, Duration.ZERO, Duration.ofMinutes(5), Duration.ofSeconds(5), "")
        app = Application.create(config)
        app.start(0)
        port = app.port()
    }
}
