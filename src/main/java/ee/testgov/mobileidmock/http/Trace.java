package ee.testgov.mobileidmock.http;

import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.concurrent.ThreadLocalRandom;

/** The {@code time} and {@code traceId} fields MID REST adds to its answers (since 5.2.1), as DEMO fills them. */
public final class Trace {

    private static final DateTimeFormatter TIME = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss");
    /** The service reports its local time, without a zone. */
    private static final ZoneId ZONE = ZoneId.of("Europe/Tallinn");

    private Trace() {
    }

    /** The current Estonian time without zone or fraction, as in {@code 2026-11-23T23:47:45}. */
    public static String time() {
        return LocalDateTime.now(ZONE).format(TIME);
    }

    /** A fresh 32-digit hexadecimal trace id, as in {@code 6b04b481c507e6ad4c10e4460bc6fb7b}. */
    public static String id() {
        ThreadLocalRandom random = ThreadLocalRandom.current();
        return String.format("%016x%016x", random.nextLong(), random.nextLong());
    }
}
