package ee.testgov.mobileidmock.demo

import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.net.http.HttpTimeoutException
import java.security.cert.X509Certificate
import java.time.Duration

/**
 * Sends cases to one service, one request at a time, and returns what was exchanged, in the form of a
 * fixture: the request as the case wrote it, the answer's status, headers and raw body reduced to
 * placeholders ({@link Template}), and the facts about the certificate and the signature that the
 * placeholders stand for. It refuses to send more than its request budget and pauses between requests:
 * SK's DEMO is shared and is never to be loaded. A run ends without a verdict ({@link Unavailable}) when
 * the service does not answer, answers 5xx, or the first request is answered by something in front of it.
 */
class CaseRunner {

    /**
     * The service did not answer, answered 5xx, or was not reached: nothing can be said about drift
     * from this run.
     */
    static class Unavailable extends RuntimeException {
        Unavailable(String message, Throwable cause = null) { super(message, cause) }
    }

    /**
     * Whether an answer to the first request of a run comes from something in front of the service (a
     * filter, a rate limit, a login or maintenance page) and not from the service: 403, 429, a
     * redirect, or an HTML page. No fixture holds such an answer, and the first request of a run is
     * the version line, which needs no relying party and sends nothing.
     *
     * Only the first request is judged this way. Once the service itself has answered, every later
     * answer is compared with its fixture, a 403 included: a rule that set such answers aside all
     * through a run would also set aside a service that began to answer them, which is drift.
     */
    static boolean notTheService(int status, String contentType) {
        status == 403 || status == 429 || (status >= 300 && status < 400) ||
                (contentType ?: "").toLowerCase(Locale.ROOT).startsWith("text/html")
    }

    final String baseUrl
    final int budget
    final long pauseMs
    int used = 0
    /** How long the last request took, from sending it to having its answer: the pause before it is not part of it. */
    private long lastElapsedMs = 0
    /** The names in the subjects of the certificates the answers carried: for {@link Hygiene}, never for a file. */
    final Set<String> persons = []

    private final HttpClient http = HttpClient.newBuilder().version(HttpClient.Version.HTTP_1_1)
            .connectTimeout(Duration.ofSeconds(10)).build()

    CaseRunner(String baseUrl, int budget, long pauseMs) {
        this.baseUrl = baseUrl
        this.budget = budget
        this.pauseMs = pauseMs
    }

    /** The exchanges of a case about {@code who}, one per step: of a repeated status poll only the last answer is kept. */
    List<Map> run(DemoCase demoCase, Persona.Identity who) {
        String sessionId = null
        Map init = null
        X509Certificate certificate = null
        demoCase.steps.collect { step ->
            HttpResponse<byte[]> response = null
            long elapsedMs = 0
            int polls = 0
            while (polls < step.repeatWhileRunning) {
                response = send(step, who, sessionId)
                elapsedMs = lastElapsedMs
                polls++
                if (Template.object(Template.text(response.body()))?.get("state")?.textValue() != "RUNNING") {
                    break
                }
            }
            String raw = Template.text(response.body())
            sessionId = Template.object(raw)?.get("sessionID")?.textValue() ?: sessionId
            init = step.body?.hash ? step.body : init

            def reduced = Template.reduce(raw, who)
            Map facts = [:]
            if (reduced.certificate != null) {
                certificate = reduced.certificate
                persons.addAll(CertificateProfile.names(certificate))
                facts.certificate = CertificateProfile.of(certificate, who)
            }
            if (reduced.signature != null) {
                facts.signature = Crypto.signatureFacts(reduced.signature, Base64.decoder.decode(init.hash as String), init.hashType as String, certificate)
            }
            if (reduced.escaped) {
                facts.writtenWithEscapes = reduced.escaped
            }
            [request  : [method: step.method, path: step.path] + (step.body == null ? [:] : [body: step.body]),
             response : [status: response.statusCode(), headers: Template.reduceHeaders(response.headers().map()), body: reduced.body]] +
                    (facts ? [facts: facts] : [:]) + [elapsedMs: elapsedMs, polls: polls]
        }
    }

    private HttpResponse<byte[]> send(DemoCase.Step step, Persona.Identity who, String sessionId) {
        if (used >= budget) {
            throw new IllegalStateException("request budget of ${budget} is used up; nothing more is sent to ${baseUrl}")
        }
        if (used > 0 && pauseMs > 0) {
            Thread.sleep(pauseMs)
        }
        used++

        String path = step.path.replace(Template.SESSION_ID, sessionId ?: "no-session")
        def timeoutMs = (path =~ /timeoutMs=(\d+)/).with { it.find() ? it.group(1) as long : 10_000L }
        def request = HttpRequest.newBuilder(URI.create(baseUrl + path))
                .timeout(Duration.ofMillis(timeoutMs + 20_000))
                .header("Accept", "application/json")
        if (step.method == "POST") {
            String body = Template.JSON.writeValueAsString(Template.expand(step.body, who))
            request.header("Content-Type", "application/json").POST(HttpRequest.BodyPublishers.ofString(body))
        } else {
            request.GET()
        }

        HttpResponse<byte[]> response
        long started = System.nanoTime()
        try {
            response = http.send(request.build(), HttpResponse.BodyHandlers.ofByteArray())
        } catch (HttpTimeoutException | IOException e) {
            throw new Unavailable("${step.method} ${step.path}: ${e}", e)
        }
        lastElapsedMs = (System.nanoTime() - started).intdiv(1_000_000)
        if (response.statusCode() >= 500) {
            throw new Unavailable("${step.method} ${step.path}: HTTP ${response.statusCode()}")
        }
        String contentType = response.headers().firstValue("Content-Type").orElse(null)
        if (used == 1 && notTheService(response.statusCode(), contentType)) {
            throw new Unavailable("${step.method} ${step.path}: HTTP ${response.statusCode()} (${contentType ?: 'no content type'}) " +
                    "to the first request: something in front of the service answered, not the service")
        }
        response
    }
}
