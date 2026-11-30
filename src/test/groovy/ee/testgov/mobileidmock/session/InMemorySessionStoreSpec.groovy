package ee.testgov.mobileidmock.session

import spock.lang.Specification

import java.time.Duration
import java.time.Instant

/**
 * The bound of the session store (README, "Known differences"): never more sessions than the bound,
 * and a session dropped for it is not found, which the status route answers as an unknown session.
 * Caffeine evicts on the executor it is given: the caller's thread here, so nothing waits.
 */
class InMemorySessionStoreSpec extends Specification {

    static final int BOUND = 8

    def store = new InMemorySessionStore(Duration.ofMinutes(5), BOUND, { Runnable r -> r.run() })

    def "the store never holds more sessions than its bound, and a dropped session is not found"() {
        when:
        def ids = (1..10 * BOUND).collect { "session-$it".toString() }
        def sizes = ids.collect { id ->
            store.save(new Session(id, SessionType.SIGNATURE, Instant.now(), "USER_CANCELLED", null, null))
            store.size()
        }
        def kept = ids.findAll { store.find(it).isPresent() }

        then:
        sizes.max() == BOUND
        kept.size() == BOUND
        (ids - kept).every { store.find(it) == Optional.empty() }
    }

    def "below the bound every session is found"() {
        when:
        def ids = (1..BOUND).collect { "session-$it".toString() }
        ids.each { store.save(new Session(it, SessionType.AUTHENTICATION, Instant.now(), "OK", null, null)) }

        then:
        ids.every { store.find(it).map { s -> s.sessionId() } == Optional.of(it) }
    }
}
