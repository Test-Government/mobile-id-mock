package ee.testgov.mobileidmock.session;

import java.util.Optional;

/**
 * Storage seam for sessions; default implementation is {@link InMemorySessionStore}. The interface
 * lets an alternative (e.g. Redis-backed) be dropped in without touching flow logic.
 */
public interface SessionStore {

    void save(Session session);

    Optional<Session> find(String sessionId);
}
