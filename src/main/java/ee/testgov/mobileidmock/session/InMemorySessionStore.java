package ee.testgov.mobileidmock.session;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.time.Duration;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Optional;
import java.util.concurrent.locks.ReentrantLock;
import java.util.function.Consumer;
import java.util.function.LongSupplier;

/**
 * In-memory {@link SessionStore}: one map in the order of saving, behind one lock.
 *
 * <ul>
 * <li><b>Retention.</b> A session is found for {@code ttl} after it was saved and not after that.
 *     Saving a session under an id the store already holds replaces it, starts its retention
 *     again and makes it the newest. The mock saves a session once, when it is created.</li>
 * <li><b>Bound.</b> The store never holds more than {@link #MAX_SESSIONS}. A save into a full
 *     store first removes what has expired and then, if the store is still full, the session
 *     saved longest ago: the oldest go first, the one just saved never does. A removed session is
 *     not found, like one that expired or never existed.</li>
 * <li><b>Order.</b> Every session has the same retention, so the order of saving is the order of
 *     expiry too: expiry and the bound both take from the head of the map, and a save or a find
 *     does a constant amount of work for each session it removes.</li>
 * <li><b>Memory.</b> Expired sessions are removed by the next save or find, not by a timer. A
 *     store that is not used keeps what it holds, at most the bound, until then.</li>
 * <li><b>Count.</b> {@link #live()} and {@link #evicted()} are what the mock's metrics report.</li>
 * <li><b>Log.</b> Sessions removed for the bound, not for their age, are counted and reported in
 *     one {@code WARN} line at most every {@link #REPORT_INTERVAL}: the first at once, the rest
 *     by a later save or find.</li>
 * </ul>
 */
public final class InMemorySessionStore implements SessionStore {

    /**
     * A fixed bound, not a setting: it keeps whoever can reach the mock from filling the heap with
     * sessions. A session holds at most a signature and a certificate, a few kilobytes. A client
     * reaches the bound by creating more sessions than this within one retention period.
     */
    public static final int MAX_SESSIONS = 10_000;

    /** The shortest time between two log lines about sessions removed for the bound. */
    static final Duration REPORT_INTERVAL = Duration.ofSeconds(10);

    private static final Logger log = LoggerFactory.getLogger(InMemorySessionStore.class);

    private record Entry(Session session, long savedAtNanos) {
    }

    private final long ttlNanos;
    private final int maxSessions;
    private final LongSupplier nanoClock;
    private final Consumer<String> warn;

    private final ReentrantLock lock = new ReentrantLock();
    /** In the order of saving, the oldest first. Read and written under {@link #lock} only. */
    private final LinkedHashMap<String, Entry> sessions = new LinkedHashMap<>();
    /** Sessions removed for the bound since the last log line. Under {@link #lock}. */
    private long unreported;
    /** Sessions removed for the bound since the store was made. Under {@link #lock}. */
    private long evicted;
    private long lastReportNanos;
    private boolean reported;

    public InMemorySessionStore(Duration ttl) {
        this(ttl, MAX_SESSIONS, System::nanoTime, log::warn);
    }

    /**
     * @param nanoClock a clock like {@link System#nanoTime()}: a test passes its own to let time pass
     * @param warn      takes the log line about sessions removed for the bound
     */
    InMemorySessionStore(Duration ttl, int maxSessions, LongSupplier nanoClock, Consumer<String> warn) {
        if (ttl.isNegative() || maxSessions < 1) {
            throw new IllegalArgumentException("ttl must not be negative and the bound must be at least 1");
        }
        this.ttlNanos = saturatedNanos(ttl);
        this.maxSessions = maxSessions;
        this.nanoClock = nanoClock;
        this.warn = warn;
    }

    @Override
    public void save(Session session) {
        String report;
        lock.lock();
        try {
            // The clock is read under the lock, so the order of the map is the order of these times.
            long now = nanoClock.getAsLong();
            // Removed first, so that a session saved again goes to the end of the order.
            sessions.remove(session.sessionId());
            removeExpired(now);
            Iterator<Entry> oldest = sessions.values().iterator();
            while (sessions.size() >= maxSessions) {
                oldest.next();
                oldest.remove();
                unreported++;
                evicted++;
            }
            sessions.put(session.sessionId(), new Entry(session, now));
            report = report(now);
        } finally {
            lock.unlock();
        }
        if (report != null) {
            warn.accept(report);
        }
    }

    @Override
    public Optional<Session> find(String sessionId) {
        String report;
        Entry entry;
        lock.lock();
        try {
            long now = nanoClock.getAsLong();
            removeExpired(now);
            entry = sessions.get(sessionId);
            report = report(now);
        } finally {
            lock.unlock();
        }
        if (report != null) {
            warn.accept(report);
        }
        return Optional.ofNullable(entry).map(Entry::session);
    }

    /** The number of sessions held, those included that have expired and are not yet removed. */
    int size() {
        lock.lock();
        try {
            return sessions.size();
        } finally {
            lock.unlock();
        }
    }

    /** The number of sessions that are still found: what has expired is removed first. */
    public int live() {
        lock.lock();
        try {
            removeExpired(nanoClock.getAsLong());
            return sessions.size();
        } finally {
            lock.unlock();
        }
    }

    /** The number of sessions removed for the bound, not for their age, since the store was made. */
    public long evicted() {
        lock.lock();
        try {
            return evicted;
        } finally {
            lock.unlock();
        }
    }

    /** Removes from the head what has expired; the first session that has not ends the search. */
    private void removeExpired(long now) {
        Iterator<Entry> oldest = sessions.values().iterator();
        while (oldest.hasNext() && now - oldest.next().savedAtNanos() >= ttlNanos) {
            oldest.remove();
        }
    }

    /** The log line that is due, or {@code null}: nothing to report, or the last line is too recent. */
    private String report(long now) {
        if (unreported == 0 || (reported && now - lastReportNanos < REPORT_INTERVAL.toNanos())) {
            return null;
        }
        String line = unreported + " session(s) removed before their retention was over, the oldest first:"
                + " the store is at its bound of " + maxSessions + " sessions."
                + " A status poll for a removed session is answered 404."
                + " Under a load test, lower SESSION_TTL_MINUTES."
                + " (At most one such line in " + REPORT_INTERVAL.toSeconds() + " s.)";
        unreported = 0;
        lastReportNanos = now;
        reported = true;
        return line;
    }

    private static long saturatedNanos(Duration ttl) {
        try {
            return ttl.toNanos();
        } catch (ArithmeticException e) {
            return Long.MAX_VALUE;
        }
    }
}
