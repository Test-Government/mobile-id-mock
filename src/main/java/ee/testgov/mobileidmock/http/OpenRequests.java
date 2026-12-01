package ee.testgov.mobileidmock.http;

import org.eclipse.jetty.http.HttpHeader;
import org.eclipse.jetty.server.Handler;
import org.eclipse.jetty.server.Request;
import org.eclipse.jetty.server.Response;
import org.eclipse.jetty.util.Callback;

import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Counts the requests that have arrived and are not answered yet. It stands in front of the web
 * framework, so a request is open from its arrival until the last byte of its answer is written, or
 * the writing failed. The stop of the mock waits on it ({@code GracefulStop}).
 * <p>
 * Once the stop has begun ({@link #refuseNew}) a request that arrives, which it can only on a
 * connection that was open before, is not handed to the framework: it is answered here with 503, the
 * error body and {@code Connection: close}, so a mock that is going away starts no session. That
 * answer is a request like any other to the count. When none is open the count is closed
 * ({@link #seal}); a request that arrives after that is answered the same way, and nothing waits for
 * the answer any more.
 */
public final class OpenRequests extends Handler.Wrapper {

    /** The {@code error} of the 503 a stopping mock answers: the mock's own wording. */
    public static final String STOPPING = "Service unavailable";

    private static final long CHECK_EVERY_MS = 10;
    /** The count once it is closed: below zero, so that no request can be added to it. */
    private static final int SEALED = Integer.MIN_VALUE;

    private final AtomicInteger open = new AtomicInteger();
    private volatile boolean refusing;

    @Override
    public boolean handle(Request request, Response response, Callback callback) throws Exception {
        if (!enter()) {
            refuse(response, callback);
            return true;
        }
        Callback counted = Callback.from(callback, open::decrementAndGet);
        if (refusing) {
            refuse(response, counted);
            return true;
        }
        boolean taken;
        try {
            taken = super.handle(request, response, counted);
        } catch (Exception | Error e) {
            open.decrementAndGet();
            throw e;
        }
        if (!taken) {
            open.decrementAndGet();
        }
        return taken;
    }

    /** Adds a request to the count, unless the count is closed. */
    private boolean enter() {
        while (true) {
            int count = open.get();
            if (count < 0) {
                return false;
            }
            if (open.compareAndSet(count, count + 1)) {
                return true;
            }
        }
    }

    private static void refuse(Response response, Callback callback) {
        response.setStatus(503);
        response.getHeaders().put(HttpHeader.CONTENT_TYPE, JsonBody.CONTENT_TYPE);
        response.getHeaders().put(HttpHeader.CONNECTION, "close");
        byte[] body = Answers.json(ApiError.of(STOPPING)).text().getBytes(StandardCharsets.UTF_8);
        response.write(true, ByteBuffer.wrap(body), callback);
    }

    /** From now on a request that arrives is answered 503 and reaches no route. */
    public void refuseNew() {
        refusing = true;
    }

    public int count() {
        return Math.max(open.get(), 0);
    }

    /** Waits until no request is open, at most {@code limit}. Returns whether none is open. */
    public boolean awaitNone(Duration limit) throws InterruptedException {
        long deadline = System.nanoTime() + limit.toNanos();
        while (open.get() > 0) {
            if (System.nanoTime() >= deadline) {
                return false;
            }
            Thread.sleep(CHECK_EVERY_MS);
        }
        return true;
    }

    /**
     * Closes the count if no request is open, in one step: a request that arrived since the last look
     * is either in the count, and this returns {@code false}, or finds the count closed.
     */
    public boolean seal() {
        int count = open.get();
        return count < 0 || open.compareAndSet(0, SEALED);
    }
}
