package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.demo.Template
import spock.lang.Requires
import spock.lang.Specification
import spock.lang.TempDir
import spock.util.concurrent.PollingConditions

import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.nio.file.Files
import java.nio.file.Path
import java.time.Duration
import java.util.concurrent.TimeUnit

/**
 * The stop of the mock as a process: the jar the build made is started as the image starts it
 * ({@code java -jar}), gets a status poll and then the signal a container runtime sends, SIGTERM.
 * GracefulStopSpec shows the same inside the test's own JVM, by calling {@code stop()}; this shows
 * that the signal reaches that code and that the JVM ends afterwards. The test task hands the jar
 * over as {@code mock.jar} (build.gradle.kts); without it, in an IDE, the case is skipped.
 */
@Requires({ System.getProperty("mock.jar") })
class JarStopSpec extends Specification {

    @TempDir
    Path directory

    Process mock

    def cleanup() {
        mock?.destroyForcibly()
    }

    private static int freePort() {
        new ServerSocket(0).withCloseable { it.localPort }
    }

    def "the jar does not start with an accounts file it cannot use: one line in the log, exit code 1"() {
        given: "a file whose second entry has no end result"
        Path accounts = directory.resolve("accounts.json")
        Files.writeString(accounts, Template.JSON.writeValueAsString([accounts: [
                [nationalIdentityNumber: AdminAccountsSpec.CODE, phoneNumber: AdminAccountsSpec.PHONE, endResult: "OK"],
                [nationalIdentityNumber: AdminAccountsSpec.LT_CODE, phoneNumber: AdminAccountsSpec.LT_PHONE]]]))
        Path log = directory.resolve("mock.log")
        def builder = new ProcessBuilder(Path.of(System.getProperty("java.home"), "bin", "java").toString(),
                "-XX:+ExitOnOutOfMemoryError", "-jar", System.getProperty("mock.jar"))
        builder.environment().putAll(PORT: freePort() as String, ACCOUNTS_FILE: accounts.toString())
        builder.environment().remove("JAVA_TOOL_OPTIONS")
        builder.redirectErrorStream(true).redirectOutput(log.toFile())

        when:
        mock = builder.start()
        boolean ended = mock.waitFor(60, TimeUnit.SECONDS)

        then:
        ended
        mock.exitValue() == 1
        Files.readString(log).contains("Not started: ACCOUNTS_FILE ${accounts}: entry 2: endResult must not be null")
        !Files.readString(log).contains("listening on")
        !Files.readString(log).contains("Exception")
    }

    def "the jar answers an open status poll after SIGTERM and then ends"() {
        given: "the jar as a process of its own, with sessions that complete after 3 seconds"
        int port = freePort()
        Path log = directory.resolve("mock.log")
        def builder = new ProcessBuilder(Path.of(System.getProperty("java.home"), "bin", "java").toString(),
                "-XX:+ExitOnOutOfMemoryError", "-jar", System.getProperty("mock.jar"))
        builder.environment().putAll(PORT: port as String, COMPLETION_DELAY_MS: "3000", STOP_TIMEOUT_MS: "20000")
        builder.environment().remove("JAVA_TOOL_OPTIONS")
        builder.redirectErrorStream(true).redirectOutput(log.toFile())
        mock = builder.start()
        def http = HttpClient.newBuilder().version(HttpClient.Version.HTTP_1_1).connectTimeout(Duration.ofSeconds(2)).build()
        String base = "http://127.0.0.1:${port}"
        def get = { String path -> http.send(HttpRequest.newBuilder(URI.create(base + path)).timeout(Duration.ofSeconds(30)).GET().build(), HttpResponse.BodyHandlers.ofString()) }
        new PollingConditions(timeout: 60, delay: 0.2).eventually {
            assert mock.alive: Files.readString(log)
            assert get("/health").statusCode() == 200
        }

        and: "a session, and a status poll that is open"
        String body = Template.JSON.writeValueAsString(MockSpec.sessionRequest(MockSpec.CANCEL_PHONE, MockSpec.CANCEL_CODE))
        def created = http.send(HttpRequest.newBuilder(URI.create("${base}${MockSpec.BASE}/signature"))
                .header("Content-Type", "application/json").POST(HttpRequest.BodyPublishers.ofString(body)).build(), HttpResponse.BodyHandlers.ofString())
        assert created.statusCode() == 200
        String session = Template.JSON.readValue(created.body(), Map).sessionID
        def poll = http.sendAsync(HttpRequest.newBuilder(URI.create("${base}${MockSpec.BASE}/signature/session/${session}?timeoutMs=20000")).GET().build(),
                HttpResponse.BodyHandlers.ofString())
        // Nothing outside the process shows that the poll has arrived; a second is ample on loopback,
        // and the mock's own log line is held to "1 open request(s)" below, so a poll that came late
        // fails this case instead of passing it for the wrong reason.
        sleep(1000)
        assert !poll.done

        when: "SIGTERM, which is what destroy() sends"
        long signalled = System.nanoTime()
        mock.destroy()
        def answer = poll.get(15, TimeUnit.SECONDS)
        boolean ended = mock.waitFor(15, TimeUnit.SECONDS)
        long tookMs = (System.nanoTime() - signalled).intdiv(1_000_000)

        then: "the poll was open when the signal came, and got the answer it was waiting for"
        Files.readString(log).contains("Stopping: no new connection is accepted, 1 open request(s)")
        answer.statusCode() == 200
        Template.JSON.readValue(answer.body(), Map).state == "COMPLETE"
        Template.JSON.readValue(answer.body(), Map).result == "USER_CANCELLED"

        and: "the process ended by the signal, after the session completed and long before the stop timeout"
        ended
        mock.exitValue() == 143
        tookMs < 15_000
    }
}
