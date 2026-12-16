package ee.testgov.mobileidmock.config;

import java.time.Duration;

/**
 * Runtime configuration, bound from environment variables (then system properties, then defaults).
 * Values mirror the Mobile-ID DEMO environment.
 */
public record MockConfig(
        int port,
        String pkiBaseUrl,
        String pkiCa,
        Duration pkiTimeout,
        String relyingPartyUuid,
        String relyingPartyName,
        Duration completionDelay,
        Duration sessionTtl,
        Duration stopTimeout,
        String accountsFile
) {

    /** MID REST base path the mock serves under, matching the real DEMO service ({@code tsp.demo.sk.ee/mid-api}). */
    public static final String BASE_PATH = "/mid-api";

    /** DEMO relying party credentials (public, from the Mobile-ID documentation). */
    public static final String DEMO_RP_UUID = "00000000-0000-0000-0000-000000000000";
    public static final String DEMO_RP_NAME = "DEMO";

    /**
     * How long open requests get to finish after the stop signal, in milliseconds. The Helm chart's
     * guard on {@code terminationGracePeriodSeconds} carries the same figure; scripts/chart.sh compares them.
     */
    public static final long DEFAULT_STOP_TIMEOUT_MS = 20_000;

    /** The variable that names the file of accounts to start with. Empty, the default: no file. */
    public static final String ACCOUNTS_FILE = "ACCOUNTS_FILE";

    /** Defaults suitable for local/test use without any environment configuration. */
    public static MockConfig defaults() {
        return new MockConfig(
                8080,
                "http://eid-test-pki:8082",
                "community-eidq2021e",
                Duration.ofSeconds(10),
                DEMO_RP_UUID,
                DEMO_RP_NAME,
                Duration.ofSeconds(1),
                Duration.ofMinutes(5),
                Duration.ofMillis(DEFAULT_STOP_TIMEOUT_MS),
                ""
        );
    }

    /** Configuration resolved from the environment, overriding {@link #defaults()}. */
    public static MockConfig fromEnv() {
        MockConfig d = defaults();
        return new MockConfig(
                intValue("PORT", d.port()),
                value("PKI_BASE_URL", d.pkiBaseUrl()),
                value("PKI_CA", d.pkiCa()),
                Duration.ofMillis(longValue("PKI_TIMEOUT_MS", d.pkiTimeout().toMillis())),
                value("RP_UUID", d.relyingPartyUuid()),
                value("RP_NAME", d.relyingPartyName()),
                Duration.ofMillis(longValue("COMPLETION_DELAY_MS", d.completionDelay().toMillis())),
                Duration.ofMinutes(longValue("SESSION_TTL_MINUTES", d.sessionTtl().toMinutes())),
                Duration.ofMillis(longValue("STOP_TIMEOUT_MS", d.stopTimeout().toMillis())),
                value("ACCOUNTS_FILE", d.accountsFile())
        );
    }

    private static String value(String key, String fallback) {
        String env = System.getenv(key);
        if (env != null && !env.isBlank()) {
            return env;
        }
        return System.getProperty(key, fallback);
    }

    private static int intValue(String key, int fallback) {
        return Integer.parseInt(value(key, Integer.toString(fallback)));
    }

    private static long longValue(String key, long fallback) {
        return Long.parseLong(value(key, Long.toString(fallback)));
    }
}
