package ee.testgov.mobileidmock.demo

import com.sun.net.httpserver.HttpServer
import spock.lang.Specification

/**
 * When a run of {@link CaseRunner} ends without a verdict, against a made-up service on this machine:
 * the rule must not turn an answer of something in front of DEMO into drift, and must not turn drift
 * into "no verdict".
 */
class CaseRunnerSpec extends Specification {

    HttpServer server
    /** What the made-up service answers, one entry per request, in order: [status, content type, body]. */
    List<List> answers = []

    def setup() {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { exchange ->
            def (int status, String contentType, String body) = answers.remove(0)
            if (contentType) {
                exchange.responseHeaders.add("Content-Type", contentType)
            }
            if (status >= 300 && status < 400) {
                exchange.responseHeaders.add("Location", "http://login.example.invalid/")
            }
            byte[] bytes = body.bytes
            exchange.sendResponseHeaders(status, bytes.length == 0 ? -1 : bytes.length)
            if (bytes.length > 0) {
                exchange.responseBody.write(bytes)
            }
            exchange.close()
        }
        server.start()
    }

    def cleanup() {
        server.stop(0)
    }

    private CaseRunner runner() {
        new CaseRunner("http://127.0.0.1:${server.address.port}", 10, 0)
    }

    private static DemoCase version(String name = "version") {
        new DemoCase(name: name, persona: Persona.EIDQ_2021E, steps: [DemoCase.get("/version")])
    }

    private static final List VERSION = [200, "text/plain;charset=UTF-8", "Version: 1"]

    def "the first request answered by something in front of the service ends the run without a verdict"() {
        given:
        answers << [status, contentType, body]
        def runner = runner()

        when:
        runner.run(version(), Persona.EIDQ_2021E.onMock)

        then:
        def e = thrown(CaseRunner.Unavailable)
        e.message.contains("to the first request")
        runner.used == 1

        where:
        status | contentType                | body
        403    | "application/json"         | '{"error":"Forbidden"}'
        403    | null                       | ""
        429    | "text/plain"               | "slow down"
        302    | null                       | ""
        307    | "text/html"                | "<html>moved</html>"
        200    | "text/html; charset=utf-8" | "<html>maintenance</html>"
        200    | "TEXT/HTML"                | "<html>log in</html>"
    }

    def "a service that answers 5xx or not at all ends the run without a verdict, at any request"() {
        given:
        answers << VERSION << [503, "text/plain", "down"]
        def runner = runner()
        runner.run(version(), Persona.EIDQ_2021E.onMock)

        when:
        runner.run(version("again"), Persona.EIDQ_2021E.onMock)

        then:
        thrown(CaseRunner.Unavailable)

        when:
        server.stop(0)
        runner.run(version("once more"), Persona.EIDQ_2021E.onMock)

        then:
        thrown(CaseRunner.Unavailable)
    }

    def "once the service has answered, a #status later in the run is an answer to compare, so that it shows as drift"() {
        given:
        answers << VERSION << [status, contentType, body]
        def runner = runner()
        runner.run(version(), Persona.EIDQ_2021E.onMock)

        when:
        def exchanges = runner.run(version("again"), Persona.EIDQ_2021E.onMock)

        then:
        exchanges[0].response.status == status
        Comparison.differences([exchanges: [[request: [method: "GET", path: "/version"],
                                             response: [status: 200, headers: ["content-type": ["text/plain;charset=UTF-8"]], body: "Version: 1"]]]],
                exchanges, true)

        where:
        status | contentType        | body
        403    | "application/json" | '{"error":"Forbidden"}'
        429    | "text/plain"       | "slow down"
        302    | "text/html"        | "<html>moved</html>"
    }

    def "the first answer of the service itself is taken, whatever its status"() {
        given:
        answers << [status, "application/json", '{"error":"x"}']

        expect:
        runner().run(version(), Persona.EIDQ_2021E.onMock)[0].response.status == status

        where:
        status << [200, 400, 401, 404, 405]
    }
}
