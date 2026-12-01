package ee.testgov.mobileidmock.session;

import com.github.benmanes.caffeine.cache.Cache;
import com.github.benmanes.caffeine.cache.Caffeine;

import java.time.Duration;
import java.util.Optional;

/**
 * In-memory {@link SessionStore} backed by Caffeine; sessions expire {@code ttl} after write.
 */
public final class InMemorySessionStore implements SessionStore {

    private final Cache<String, Session> cache;

    public InMemorySessionStore(Duration ttl) {
        this.cache = Caffeine.newBuilder()
                .expireAfterWrite(ttl)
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
}
