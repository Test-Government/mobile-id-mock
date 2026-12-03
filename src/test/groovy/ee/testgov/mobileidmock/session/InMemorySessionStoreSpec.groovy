package ee.testgov.mobileidmock.session

import ee.testgov.mobileidmock.metrics.MockMetrics
import spock.lang.Specification

import java.time.Duration
import java.time.Instant
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.Callable
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * The session store (README, "Known differences"): a session is kept for its retention, never
 * more sessions than the bound, the oldest go first when the bound is reached, and a session
 * removed for it is not found, which the status route answers as an unknown session. Time is the
 * test's own clock, and the log lines about the bound are collected in {@code warnings}.
 */
class InMemorySessionStoreSpec extends Specification {

    static final int BOUND = 8
    static final int HALF = 4
    static final Duration TTL = Duration.ofMinutes(5)

    def nanos = new AtomicLong(1_000_000)
    def warnings = new CopyOnWriteArrayList<String>()
    def store = new InMemorySessionStore(TTL, BOUND, { nanos.get() }, { String line -> warnings << line })

    def "the store never holds more sessions than its bound, and a dropped session is not found"() {
        when:
        def ids = ids(1..10 * BOUND)
        def sizes = ids.collect { id ->
            save(id)
            store.size()
        }
        def kept = ids.findAll { store.find(it).isPresent() }

        then: "the sessions kept are the last ones saved"
        sizes.max() == BOUND
        kept == ids.takeRight(BOUND)
        (ids - kept).every { store.find(it) == Optional.empty() }
    }

    def "below the bound every session is found"() {
        when:
        def ids = ids(1..BOUND)
        ids.each { store.save(new Session(it, SessionType.AUTHENTICATION, Instant.now(), "OK", null, null)) }

        then:
        ids.every { store.find(it).map { s -> s.sessionId() } == Optional.of(it) }
        warnings.empty
    }

    def "a burst into a full store is all found afterwards, and the oldest sessions are the ones gone"() {
        given: "a full store"
        def old = ids(1..BOUND)
        old.each { save(it) }

        when: "a burst of new sessions, none polled until all are created"
        def burst = ids(BOUND + 1..BOUND + 5)
        burst.each { save(it) }

        then:
        burst.every { store.find(it).isPresent() }
        old.take(5).every { store.find(it) == Optional.empty() }
        old.drop(5).every { store.find(it).isPresent() }
        store.size() == BOUND
    }

    def "what the metrics read: the sessions removed for the bound are counted, the expired ones are not live"() {
        given:
        def metrics = new MockMetrics()
        metrics.sessionsLive(store, { it.live() })
        metrics.sessionsEvicted(store, { it.evicted() })

        when: "a full store and three more"
        ids(1..BOUND + 3).each { save(it) }

        then:
        store.evicted() == 3
        store.live() == BOUND
        metrics.scrape().contains("\nmock_sessions_evicted_total 3.0\n")
        metrics.scrape().contains("\nmock_sessions_live ${BOUND}.0\n")

        when: "all of them expire"
        pass(TTL)

        then: "none is live, and none of them counts as removed for the bound"
        store.live() == 0
        store.evicted() == 3
        metrics.scrape().contains("\nmock_sessions_evicted_total 3.0\n")
        metrics.scrape().contains("\nmock_sessions_live 0.0\n")

        cleanup:
        metrics?.close()
    }

    def "a session is found until its retention is over, and not after"() {
        given:
        save("session-1")

        when:
        pass(TTL.minusNanos(1))

        then:
        store.find("session-1").isPresent()

        when:
        pass(Duration.ofNanos(1))

        then:
        store.find("session-1") == Optional.empty()
        store.size() == 0
    }

    def "expired sessions make room: a save into a store full of them removes nobody before their time"() {
        given: "a full store, half of it a minute older than the rest"
        def older = ids(1..HALF)
        def newer = ids(HALF + 1..BOUND)
        older.each { save(it) }
        pass(Duration.ofMinutes(1))
        newer.each { save(it) }

        when: "the older half has expired"
        pass(TTL.minusMinutes(1))
        save("session-new")

        then:
        store.size() == HALF + 1
        older.every { store.find(it) == Optional.empty() }
        (newer + "session-new").every { store.find(it).isPresent() }
        warnings.empty
    }

    def "saving a session again starts its retention again and makes it the newest"() {
        given:
        save("session-1")
        save("session-2")
        pass(Duration.ofMinutes(4))

        when: "the first is saved again, with another result"
        store.save(new Session("session-1", SessionType.SIGNATURE, Instant.now(), "TIMEOUT", null, null))

        then: "there is one session of that id, the later one"
        store.size() == 2
        store.find("session-1").get().endResult() == "TIMEOUT"

        when: "the store is filled up and one more is saved"
        ids(3..BOUND).each { save(it) }
        save("session-over")

        then: "the oldest by the last save goes, not the one saved again"
        store.find("session-2") == Optional.empty()
        store.find("session-1").isPresent()

        when: "five minutes after the first save of the first session"
        pass(Duration.ofMinutes(1))

        then:
        store.find("session-1").isPresent()

        when: "five minutes after its second save"
        pass(Duration.ofMinutes(4))

        then:
        store.find("session-1") == Optional.empty()
    }

    def "sessions removed for the bound are reported in one line at most every ten seconds, with their number"() {
        given: "a full store"
        ids(1..BOUND).each { save(it) }

        when: "one session is removed for the bound"
        save("session-a")

        then: "it is reported at once"
        warnings.size() == 1
        warnings[0].startsWith("1 session(s) removed before their retention was over, the oldest first")
        warnings[0].contains("bound of $BOUND sessions")
        warnings[0].contains("404")
        warnings[0].contains("SESSION_TTL_MINUTES")

        when: "a burst removes many more within the interval"
        pass(Duration.ofSeconds(1))
        ids(100..<140).each { save(it) }
        pass(InMemorySessionStore.REPORT_INTERVAL.minusSeconds(1).minusNanos(1))
        store.find("session-100")

        then: "no further line"
        warnings.size() == 1

        when: "the interval is over and the store is used, here by a poll"
        pass(Duration.ofNanos(1))
        store.find("session-100")

        then: "one line counts them all"
        warnings.size() == 2
        warnings[1].startsWith("40 session(s) removed")

        when: "nothing more is removed for the bound"
        pass(InMemorySessionStore.REPORT_INTERVAL)
        store.find("session-100")
        pass(TTL)
        save("session-b")

        then: "no line: expiry is not reported"
        store.size() == 1
        warnings.size() == 2
    }

    def "under concurrent saves and finds the bound holds and the sessions saved last are all present"() {
        given: "a store of the real clock, writers that save far past the bound and readers that poll meanwhile"
        int bound = 1_000
        int writers = 8
        int early = 5_000
        int late = bound.intdiv(writers)
        def lines = new AtomicInteger()
        def concurrent = new InMemorySessionStore(TTL, bound, { System.nanoTime() }, { String line -> lines.incrementAndGet() })
        def maxSize = new AtomicInteger()
        def done = new AtomicBoolean()
        def lastWave = new CyclicBarrier(writers)
        def pool = Executors.newFixedThreadPool(writers + 2)

        when:
        long started = System.nanoTime()
        def readers = (1..2).collect { r ->
            pool.submit({
                def random = new Random(r)
                while (!done.get()) {
                    concurrent.find("early-${random.nextInt(writers)}-${random.nextInt(early)}".toString())
                    maxSize.accumulateAndGet(concurrent.size(), Math::max)
                }
            } as Callable)
        }
        def written = (0..<writers).collect { w ->
            pool.submit({
                (0..<early).each {
                    concurrent.save(session("early-$w-$it"))
                    maxSize.accumulateAndGet(concurrent.size(), Math::max)
                }
                // Every writer has finished its early sessions: from here on exactly `bound`
                // sessions are saved, by all writers at once.
                lastWave.await(60, TimeUnit.SECONDS)
                (0..<late).each { concurrent.save(session("late-$w-$it")) }
            } as Callable)
        }
        written.each { it.get(120, TimeUnit.SECONDS) }
        done.set(true)
        readers.each { it.get(60, TimeUnit.SECONDS) }
        long intervals = (System.nanoTime() - started).intdiv(InMemorySessionStore.REPORT_INTERVAL.toNanos())

        then: "never more than the bound"
        maxSize.get() == bound
        concurrent.size() == bound

        and: "the last `bound` sessions saved are all there, and none of the earlier ones"
        (0..<writers).every { w -> (0..<late).every { concurrent.find("late-$w-$it".toString()).isPresent() } }
        (0..<writers).every { w -> (0..<early).every { concurrent.find("early-$w-$it".toString()) == Optional.empty() } }

        and: "tens of thousands of sessions removed for the bound made one line, and one more for every interval the test took"
        lines.get() >= 1
        lines.get() <= 1 + intervals

        cleanup:
        pool.shutdownNow()
    }

    private static List<String> ids(Range<Integer> numbers) {
        numbers.collect { "session-$it".toString() }
    }

    private static Session session(String id) {
        new Session(id.toString(), SessionType.SIGNATURE, Instant.now(), "USER_CANCELLED", null, null)
    }

    private void save(String id) {
        store.save(session(id))
    }

    private void pass(Duration time) {
        nanos.addAndGet(time.toNanos())
    }
}
