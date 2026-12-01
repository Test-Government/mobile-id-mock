package ee.testgov.mobileidmock.session;

import com.github.benmanes.caffeine.cache.Cache;
import com.github.benmanes.caffeine.cache.Caffeine;

import java.time.Duration;
import java.util.Optional;
import java.util.concurrent.Executor;
import java.util.concurrent.ForkJoinPool;

/**
 * In-memory {@link SessionStore} backed by Caffeine; sessions expire {@code ttl} after write, and
 * the store holds at most {@link #MAX_SESSIONS} of them. Beyond that Caffeine drops one for every
 * one saved, and which one is its choice: not necessarily the oldest, and it can be the one just
 * saved. A dropped session is not found, like one that expired or never existed.
 */
public final class InMemorySessionStore implements SessionStore {

    /**
     * A fixed bound, not a setting: it keeps whoever can reach the mock from filling the heap with
     * sessions, and no use of a mock comes near it. A session holds at most a signature and a
     * certificate, a few kilobytes.
     */
    public static final long MAX_SESSIONS = 10_000;

    private final Cache<String, Session> cache;

    public InMemorySessionStore(Duration ttl) {
        this(ttl, MAX_SESSIONS, ForkJoinPool.commonPool());
    }

    /**
     * @param executor runs Caffeine's eviction; the default is Caffeine's own, off the caller's
     *                 thread, so the size passes the bound for a moment. A test passes
     *                 {@code Runnable::run} to have it within {@link #save}.
     */
    InMemorySessionStore(Duration ttl, long maxSessions, Executor executor) {
        this.cache = Caffeine.newBuilder()
                .expireAfterWrite(ttl)
                .maximumSize(maxSessions)
                .executor(executor)
                .build();
    }

    @Override
    public void save(Session session) {
        cache.put(session.sessionId(), session);
    }

    @Override
    public Optional<Session> find(String sessionId) {
        return Optional.ofNullable(cache.getIfPresent(sessionId));
    }

    /** The number of sessions held, those included that have expired and are not yet removed. */
    long size() {
        return cache.estimatedSize();
    }
}
