package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.demo.Template
import ee.testgov.mobileidmock.http.OpenRequests
import io.restassured.response.Response
import spock.util.concurrent.PollingConditions

import java.nio.charset.StandardCharsets
import java.time.Duration
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

/**
 * The stop of the mock (http/GracefulStop): no new connection, a request that arrives on an open one
 * is refused, open requests finish, and a status poll that outlasts the stop timeout is answered as
 * it stands.
 */
class GracefulStopSpec extends MockSpec {

    def soon = new PollingConditions(timeout: 10, delay: 0.01)

    private String session() {
        postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE)).jsonPath().getString("sessionID")
    }

    /** The mock's own count of the requests it has not answered yet. */
    private int openRequests() {
        (app.jettyServer().server().handler as OpenRequests).count()
    }

    /** A status poll on a thread of its own; the mock has it as an open request when this returns. */
    private CompletableFuture<Response> openPoll(String sessionId, long timeoutMs) {
        int before = openRequests()
        def poll = CompletableFuture.supplyAsync { http().get("${BASE}/signature/session/${sessionId}?timeoutMs=${timeoutMs}") }
        soon.eventually { assert openRequests() == before + 1 }
        assert !poll.done
        poll
    }

    private static boolean refusesConnections(int port) {
        try {
            new Socket("127.0.0.1", port).close()
            false
        } catch (ConnectException ignored) {
            true
        }
    }

    /** Sends a request as written on a connection and reads one answer: its status, headers and body. */
    private static Map exchange(Socket connection, String request) {
        connection.outputStream.write(request.getBytes(StandardCharsets.UTF_8))
        connection.outputStream.flush()
        def input = connection.inputStream
        def head = new ByteArrayOutputStream()
        while (!head.toString("ISO-8859-1").endsWith("\r\n\r\n")) {
            int next = input.read()
            assert next >= 0: "the connection ended inside the answer's head: ${head}"
            head.write(next)
        }
        def lines = head.toString("ISO-8859-1").split("\r\n")
        Map<String, String> headers = lines.drop(1).collectEntries { [it.substring(0, it.indexOf(":")).toLowerCase(), it.substring(it.indexOf(":") + 1).trim()] }
        byte[] body = input.readNBytes(headers["content-length"] as int)
        [status: lines[0].split(" ")[1] as int, headers: headers, body: new String(body, StandardCharsets.UTF_8)]
    }

    def "a status poll that is open at the stop is answered when its session completes"() {
        given:
        startMock(delay: Duration.ofMillis(1500), stopTimeout: Duration.ofSeconds(10))
        long beforeTheSession = System.nanoTime()
        def poll = openPoll(session(), 20_000)

        when:
        long started = System.nanoTime()
        app.stop()
        long stopped = System.nanoTime()
        def answer = poll.get(5, TimeUnit.SECONDS)

        then: "the poll got the answer it was waiting for"
        answer.statusCode() == 200
        answer.jsonPath().getString("state") == "COMPLETE"
        answer.jsonPath().getString("result") == "USER_CANCELLED"

        and: "the stop waited for the session to complete, and not for the stop timeout"
        (stopped - beforeTheSession).intdiv(1_000_000) >= 1500
        (stopped - started).intdiv(1_000_000) < 8_000
    }

    def "a status poll that outlasts the stop timeout is answered RUNNING when that time is up"() {
        given: "a session that completes long after the stop timeout, which is longer than the server's idle timeout at a stop"
        startMock(delay: Duration.ofSeconds(60), stopTimeout: Duration.ofMillis(1500))
        def poll = openPoll(session(), 60_000)

        when:
        long started = System.nanoTime()
        app.stop()
        long stopTookMs = (System.nanoTime() - started).intdiv(1_000_000)
        def answer = poll.get(5, TimeUnit.SECONDS)

        then: "the answer of a poll whose timeoutMs ran out"
        answer.statusCode() == 200
        answer.jsonPath().getMap("").keySet() == ["state", "time", "traceId"] as Set
        answer.jsonPath().getString("state") == "RUNNING"

        and: "after the stop timeout, within the time for the last answers"
        stopTookMs >= 1500
        stopTookMs < 1500 + 2000 + 2000
    }

    def "no new connection is accepted while open requests finish, and none after"() {
        given:
        startMock(delay: Duration.ofMillis(2500), stopTimeout: Duration.ofSeconds(10))
        int listening = port
        def poll = openPoll(session(), 20_000)

        when:
        def stop = CompletableFuture.runAsync { app.stop() }

        then: "nothing listens"
        soon.eventually { assert refusesConnections(listening) }

        and: "while the stop is still waiting for the poll"
        !stop.done
        !poll.done

        when:
        stop.get(10, TimeUnit.SECONDS)
        def answer = poll.get(5, TimeUnit.SECONDS)

        then:
        answer.jsonPath().getString("state") == "COMPLETE"

        when:
        new Socket("127.0.0.1", listening).close()

        then:
        thrown(ConnectException)
    }

    def "a request that arrives on an open connection during the stop is answered 503 and starts no session"() {
        given: "a connection that is open and has been used before the stop, and a poll that holds the stop up"
        startMock(delay: Duration.ofMillis(2500), stopTimeout: Duration.ofSeconds(10))
        int listening = port
        def poll = openPoll(session(), 20_000)
        def connection = new Socket("127.0.0.1", listening)
        connection.soTimeout = 5000
        assert exchange(connection, "GET /health HTTP/1.1\r\nHost: mock\r\n\r\n").status == 200

        when:
        def stop = CompletableFuture.runAsync { app.stop() }
        soon.eventually { assert refusesConnections(listening) }
        String body = Template.JSON.writeValueAsString(sessionRequest(CANCEL_PHONE, CANCEL_CODE))
        def answer = exchange(connection, "POST ${BASE}/signature HTTP/1.1\r\nHost: mock\r\nContent-Type: application/json\r\n" +
                "Content-Length: ${body.getBytes(StandardCharsets.UTF_8).length}\r\n\r\n${body}")

        then: "the error body, and no sessionID"
        answer.status == 503
        answer.headers["content-type"] == "application/json"
        Template.JSON.readValue(answer.body as String, Map).keySet() == ["error", "time", "traceId"] as Set
        Template.JSON.readValue(answer.body as String, Map).error == "Service unavailable"

        and: "the connection is closed after it"
        answer.headers["connection"] == "close"
        connection.inputStream.read() == -1

        and: "the poll that was open is still answered as it would have been"
        poll.get(10, TimeUnit.SECONDS).jsonPath().getString("state") == "COMPLETE"
        stop.get(10, TimeUnit.SECONDS) == null

        cleanup:
        connection?.close()
    }

    def "a request that arrives when the stop has finished waiting is refused as well"() {
        given:
        startMock(stopTimeout: Duration.ofSeconds(30))
        def requests = app.jettyServer().server().handler as OpenRequests

        expect: "the count closes only while it is zero, and then takes no request"
        requests.seal()
        requests.count() == 0
        http().get("/health").statusCode() == 503
        requests.count() == 0
    }

    def "a mock without an open request stops at once"() {
        given:
        startMock(stopTimeout: Duration.ofSeconds(30))
        http().get("/health")

        when:
        long started = System.nanoTime()
        app.stop()

        then:
        (System.nanoTime() - started).intdiv(1_000_000) < 5_000
    }
}
