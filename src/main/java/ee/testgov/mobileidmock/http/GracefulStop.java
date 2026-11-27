package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.session.SessionService;
import org.eclipse.jetty.server.AbstractConnector;
import org.eclipse.jetty.server.Connector;
import org.eclipse.jetty.server.NetworkConnector;
import org.eclipse.jetty.server.Server;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.time.Duration;

/**
 * What the mock does between the stop signal and the end of the process.
 * <ol>
 *   <li>It stops listening: a new connection is refused. Connections that are open stay open, and a
 *       request that arrives on one from now on is answered 503 with {@code Connection: close}
 *       ({@link OpenRequests}): no session is started in a mock that is going away.</li>
 *   <li>It waits for the open requests, at most the stop timeout ({@code STOP_TIMEOUT_MS}). A status
 *       poll ends as it always does, when its session completes or its {@code timeoutMs} runs out.</li>
 *   <li>When that time is up, every poll that still waits is answered at once with the state its
 *       session is in, {@code RUNNING}: the answer a poll gets whose {@code timeoutMs} ran out.
 *       Those answers have {@link #LAST_ANSWERS} to be written.</li>
 * </ol>
 * The wait ends by closing the count of open requests while it is zero, so no request slips in
 * between the last look and the stop of the server. After that the server is stopped, and whatever
 * is still open is cut. The whole takes at most the stop timeout and {@link #LAST_ANSWERS}; the
 * Helm chart refuses a termination grace period shorter than that with a margin.
 */
public final class GracefulStop {

    /** The time the answers of the released polls have to reach the wire. */
    public static final Duration LAST_ANSWERS = Duration.ofSeconds(2);

    private static final Logger log = LoggerFactory.getLogger(GracefulStop.class);

    private GracefulStop() {
    }

    public static void run(Server server, OpenRequests requests, SessionService sessions, Duration stopTimeout) {
        // First, so that nothing reaches a route once the listening socket is seen to be gone.
        requests.refuseNew();
        for (Connector connector : server.getConnectors()) {
            // The listening socket only: the open connections are left as they are. Accepting is
            // switched off first, so that no acceptor thread goes on asking a socket that is gone.
            if (connector instanceof AbstractConnector acceptor) {
                acceptor.setAccepting(false);
            }
            if (connector instanceof NetworkConnector network) {
                network.close();
            }
        }
        log.info("Stopping: no new connection is accepted, {} open request(s) have {} ms to finish",
                requests.count(), stopTimeout.toMillis());
        try {
            long deadline = System.nanoTime() + stopTimeout.toNanos();
            if (awaitAndSeal(requests, deadline)) {
                return;
            }
            log.info("Stopping: {} request(s) still open after {} ms, open status polls are answered as they stand",
                    requests.count(), stopTimeout.toMillis());
            sessions.releasePolls();
            if (!awaitAndSeal(requests, System.nanoTime() + LAST_ANSWERS.toNanos())) {
                log.warn("Stopping: {} request(s) are cut", requests.count());
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    /** Waits until no request is open and closes the count at that moment; gives up at the deadline. */
    private static boolean awaitAndSeal(OpenRequests requests, long deadline) throws InterruptedException {
        while (true) {
            if (!requests.awaitNone(Duration.ofNanos(Math.max(deadline - System.nanoTime(), 0)))) {
                return false;
            }
            if (requests.seal()) {
                return true;
            }
        }
    }
}
