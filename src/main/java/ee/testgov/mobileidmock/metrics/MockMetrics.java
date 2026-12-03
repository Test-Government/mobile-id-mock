package ee.testgov.mobileidmock.metrics;

import ee.testgov.mobileidmock.pki.PkiRequests;
import io.micrometer.core.instrument.FunctionCounter;
import io.micrometer.core.instrument.Gauge;
import io.micrometer.core.instrument.Meter;
import io.micrometer.core.instrument.Timer;
import io.micrometer.core.instrument.binder.jvm.ClassLoaderMetrics;
import io.micrometer.core.instrument.binder.jvm.JvmGcMetrics;
import io.micrometer.core.instrument.binder.jvm.JvmMemoryMetrics;
import io.micrometer.core.instrument.binder.jvm.JvmThreadMetrics;
import io.micrometer.core.instrument.binder.system.FileDescriptorMetrics;
import io.micrometer.core.instrument.binder.system.ProcessorMetrics;
import io.micrometer.core.instrument.binder.system.UptimeMetrics;
import io.micrometer.core.instrument.config.MeterFilter;
import io.micrometer.core.instrument.distribution.DistributionStatisticConfig;
import io.micrometer.prometheusmetrics.PrometheusConfig;
import io.micrometer.prometheusmetrics.PrometheusMeterRegistry;

import java.io.IOException;
import java.lang.management.ManagementFactory;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Set;
import java.util.concurrent.TimeUnit;
import java.util.function.ToDoubleFunction;

/**
 * The mock's own numbers, in the Prometheus text format ({@code GET /metrics}). The names are those the
 * other Test-Government mocks use for the same thing, so that one dashboard reads all of them:
 * <ul>
 * <li>{@code http_server_requests_seconds}: a histogram of every answered request, by {@code method},
 *     {@code uri} (the route, never a concrete path: a session id is in no label) and {@code status}.
 *     A status poll is in it with the time it was held open.</li>
 * <li>{@code mock_sessions_live}, {@code mock_sessions_evicted_total}, {@code mock_status_polls_open}:
 *     what the mock holds.</li>
 * <li>{@code mock_pki_requests_seconds}: a histogram of the mock's requests to ee-eid-test-pki, by
 *     {@code operation} ({@code fetch}, {@code issue}) and {@code outcome} ({@code success},
 *     {@code error}, {@code timeout}).</li>
 * <li>{@code process_cpu_seconds_total}, {@code process_resident_memory_bytes} and Micrometer's
 *     {@code jvm_*}, {@code process_*} and {@code system_*} meters.</li>
 * </ul>
 * One registry per application, not a global one: two mocks in one JVM, as in the tests, count apart.
 */
public final class MockMetrics implements PkiRequests, AutoCloseable {

    /** The path of the scrape. It is the mock's own, like {@code /health}: SK's service has none. */
    public static final String PATH = "/metrics";
    /** The text format version 0.0.4, which every Prometheus reads. */
    public static final String CONTENT_TYPE = "text/plain; version=0.0.4; charset=utf-8";
    /** The {@code uri} of a request that matched no route: a path a caller made up is in no label. */
    public static final String NO_ROUTE = "NOT_FOUND";

    /** The {@code method} of a request whose method is none of {@link #METHODS}: a token a caller made up is in no label. */
    public static final String OTHER_METHOD = "OTHER";

    private static final Set<String> METHODS = Set.of("GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS", "TRACE");
    private static final String[] PKI_OPERATIONS = {"fetch", "issue"};
    private static final String[] PKI_OUTCOMES = {"success", "error", "timeout"};
    private static final String HTTP_REQUESTS = "http.server.requests";
    private static final String PKI_REQUESTS = "mock.pki.requests";

    /** Upper bounds of the histogram buckets, the same in every mock; a poll can be held for two minutes. */
    private static final double[] BUCKETS_SECONDS = {0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, 60};

    private final PrometheusMeterRegistry registry = new PrometheusMeterRegistry(PrometheusConfig.DEFAULT);
    private final JvmGcMetrics gc = new JvmGcMetrics();

    public MockMetrics() {
        double[] bucketsNanos = new double[BUCKETS_SECONDS.length];
        for (int i = 0; i < bucketsNanos.length; i++) {
            bucketsNanos[i] = BUCKETS_SECONDS[i] * 1e9;
        }
        registry.config().meterFilter(new MeterFilter() {
            @Override
            public DistributionStatisticConfig configure(Meter.Id id, DistributionStatisticConfig config) {
                if (!id.getName().equals(HTTP_REQUESTS) && !id.getName().equals(PKI_REQUESTS)) {
                    return config;
                }
                return DistributionStatisticConfig.builder().serviceLevelObjectives(bucketsNanos).build().merge(config);
            }
        });
        new JvmMemoryMetrics().bindTo(registry);
        gc.bindTo(registry);
        new JvmThreadMetrics().bindTo(registry);
        new ClassLoaderMetrics().bindTo(registry);
        new ProcessorMetrics().bindTo(registry);
        new UptimeMetrics().bindTo(registry);
        new FileDescriptorMetrics().bindTo(registry);
        // The two names every Prometheus client library gives a process, which Micrometer does not.
        if (ManagementFactory.getOperatingSystemMXBean() instanceof com.sun.management.OperatingSystemMXBean os) {
            FunctionCounter.builder("process.cpu", os, bean -> bean.getProcessCpuTime() / 1e9)
                    .baseUnit("seconds")
                    .description("CPU time the process has used, user and system")
                    .register(registry);
        }
        Gauge.builder("process.resident.memory", MockMetrics::residentBytes)
                .baseUnit("bytes")
                .description("Resident memory of the process (VmRSS); NaN where /proc does not say")
                .register(registry);
        // Every series of the PKI's requests is there from the start, at 0: the first error of a run
        // is then an increase, not a series that appears at 1.
        for (String operation : PKI_OPERATIONS) {
            for (String outcome : PKI_OUTCOMES) {
                pkiTimer(operation, outcome);
            }
        }
    }

    private Timer pkiTimer(String operation, String outcome) {
        return Timer.builder(PKI_REQUESTS)
                .description("Requests of the mock to ee-eid-test-pki")
                .tags("operation", operation, "outcome", outcome)
                .register(registry);
    }

    /** {@code mock_sessions_live}: the sessions the store holds and still finds. */
    public <T> void sessionsLive(T store, ToDoubleFunction<T> count) {
        Gauge.builder("mock.sessions.live", store, count)
                .description("Sessions the mock holds: created and not yet past their retention")
                .register(registry);
    }

    /** {@code mock_sessions_evicted_total}: the sessions removed for the store's bound, before their retention was over. */
    public <T> void sessionsEvicted(T store, ToDoubleFunction<T> count) {
        FunctionCounter.builder("mock.sessions.evicted", store, count)
                .description("Sessions removed before their retention was over, because the store was at its bound")
                .register(registry);
    }

    /** {@code mock_status_polls_open}: the status requests that wait for their session or their timeout. */
    public <T> void statusPollsOpen(T service, ToDoubleFunction<T> count) {
        Gauge.builder("mock.status.polls.open", service, count)
                .description("Status polls held open: waiting for their session to complete or their timeoutMs to pass")
                .register(registry);
    }

    /**
     * One answered request. {@code uri} is a route or {@link #NO_ROUTE}, never a concrete path;
     * {@code method} is one of the HTTP methods or {@link #OTHER_METHOD}.
     */
    public void request(String method, String uri, int status, double millis) {
        String known = METHODS.contains(method) ? method : OTHER_METHOD;
        registry.timer(HTTP_REQUESTS, "method", known, "uri", uri, "status", Integer.toString(status))
                .record(Math.round(millis * 1e6), TimeUnit.NANOSECONDS);
    }

    @Override
    public void requested(String operation, String outcome, long nanos) {
        pkiTimer(operation, outcome).record(nanos, TimeUnit.NANOSECONDS);
    }

    /** What a scrape is answered. */
    public String scrape() {
        return registry.scrape();
    }

    @Override
    public void close() {
        gc.close();
        registry.close();
    }

    /** {@code VmRSS} of {@code /proc/self/status} in bytes. */
    private static double residentBytes() {
        try {
            for (String line : Files.readAllLines(Path.of("/proc/self/status"))) {
                if (line.startsWith("VmRSS:")) {
                    return Long.parseLong(line.replaceAll("[^0-9]", "")) * 1024.0;
                }
            }
        } catch (IOException | RuntimeException e) {
            // No /proc, as outside Linux: the gauge has no value.
        }
        return Double.NaN;
    }
}
