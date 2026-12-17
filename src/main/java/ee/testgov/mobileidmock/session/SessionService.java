package ee.testgov.mobileidmock.session;

import ee.testgov.mobileidmock.config.MockConfig;
import ee.testgov.mobileidmock.dto.CertificateRequest;
import ee.testgov.mobileidmock.dto.CertificateResponse;
import ee.testgov.mobileidmock.dto.SessionRequest;
import ee.testgov.mobileidmock.dto.SessionSignature;
import ee.testgov.mobileidmock.http.BadRequestException;
import ee.testgov.mobileidmock.http.RequestValidation;
import ee.testgov.mobileidmock.http.Trace;
import ee.testgov.mobileidmock.http.UnauthorizedException;
import ee.testgov.mobileidmock.outcome.EndResult;
import ee.testgov.mobileidmock.outcome.OutcomeEngine;
import ee.testgov.mobileidmock.pki.CertAndKey;
import ee.testgov.mobileidmock.pki.CertificateProvider;
import ee.testgov.mobileidmock.pki.LeafType;
import ee.testgov.mobileidmock.pki.PersonName;
import ee.testgov.mobileidmock.signature.HashType;
import ee.testgov.mobileidmock.signature.Signer;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.math.BigInteger;
import java.time.Duration;
import java.time.Instant;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Pattern;

/**
 * Answers the certificate request, creates sessions from a resolved outcome (signature and certificate
 * for {@code OK} via {@link CertificateProvider} and {@link Signer}) and answers status queries with a
 * long poll.
 */
public final class SessionService {

    private static final Logger log = LoggerFactory.getLogger(SessionService.class);

    // SK's documentation (3.3.4) gives all three as approximate and subject to change. The minimum and
    // the default are as measured on DEMO (fixture long-poll-bounds); the maximum is the documentation's
    // upper figure, not measured: no DEMO session runs that long.
    public static final long MIN_TIMEOUT_MS = 1_000;
    public static final long MAX_TIMEOUT_MS = 120_000;
    public static final long DEFAULT_TIMEOUT_MS = 10_000;

    private static final Pattern WHOLE_NUMBER = Pattern.compile("[+-]?[0-9]+");

    private final SessionStore store;
    private final MockConfig config;
    private final OutcomeEngine outcome;
    private final CertificateProvider certificates;
    private final Signer signer;
    /** Open once the mock is stopping and the time for open requests is up: no poll waits after that. */
    private final CountDownLatch pollsReleased = new CountDownLatch(1);
    /** Status polls that are waiting for their session or their timeout. */
    private final AtomicInteger openPolls = new AtomicInteger();

    public SessionService(SessionStore store, MockConfig config, OutcomeEngine outcome,
                          CertificateProvider certificates, Signer signer) {
        this.store = store;
        this.config = config;
        this.outcome = outcome;
        this.certificates = certificates;
        this.signer = signer;
    }

    /** The signing certificate of a user, or {@code NOT_FOUND} for one without active certificates. */
    public CertificateResponse certificate(CertificateRequest request) {
        RequestValidation.certificate(request);
        authorize(request.relyingPartyUUID(), request.relyingPartyName());
        Optional<OutcomeEngine.Resolution> resolution = outcome.resolve(request.phoneNumber(), request.nationalIdentityNumber())
                .filter(r -> r.endResult() != EndResult.NOT_MID_CLIENT);
        String cert = resolution.map(r -> leaf(r, LeafType.SIGN).certificateBase64()).orElse(null);
        return new CertificateResponse(cert == null ? "NOT_FOUND" : "OK", cert, Trace.time(), Trace.id());
    }

    /** Creates a signature or authentication session and returns its id. */
    public String initSession(SessionType type, SessionRequest request) {
        HashType hashType = RequestValidation.session(request);
        byte[] hash = RequestValidation.hash(request.hash(), hashType);
        authorize(request.relyingPartyUUID(), request.relyingPartyName());

        Optional<OutcomeEngine.Resolution> resolution = outcome.resolve(request.phoneNumber(), request.nationalIdentityNumber());
        EndResult endResult = resolution.map(OutcomeEngine.Resolution::endResult).orElse(EndResult.NOT_MID_CLIENT);
        SessionSignature signature = null;
        String cert = null;
        if (endResult == EndResult.OK) {
            CertAndKey leaf = leaf(resolution.get(), type == SessionType.AUTHENTICATION ? LeafType.AUTH : LeafType.SIGN);
            signature = signer.sign(leaf.privateKey(), hash, hashType);
            cert = type == SessionType.AUTHENTICATION ? leaf.certificateBase64() : null;
        }
        Session session = new Session(UUID.randomUUID().toString(), type,
                Instant.now().plus(config.completionDelay()), endResult.name(), signature, cert);
        store.save(session);
        // The account by its number, never the phone and identity numbers of the request.
        log.info("{} session {} of {} resolved to {}", type, session.sessionId(),
                resolution.map(r -> "account " + r.account()).orElse("a pair that is not an account"), endResult);
        return session.sessionId();
    }

    /**
     * Resolves the long-poll {@code timeoutMs} query parameter. A missing or blank value uses the
     * default. A whole number, with or without a sign and however large, is silently brought into
     * [{@value #MIN_TIMEOUT_MS}, {@value #MAX_TIMEOUT_MS}] ms, as the documentation describes it.
     * Anything else is rejected (HTTP 400) with DEMO's message (fixture {@code long-poll-bounds}).
     * Which spellings of a number DEMO accepts is not known beyond plain digits; the sign and the
     * unbounded size are this mock's reading.
     */
    public static long clampTimeout(String raw) {
        if (raw == null || raw.isBlank()) {
            return DEFAULT_TIMEOUT_MS;
        }
        String value = raw.strip();
        if (!WHOLE_NUMBER.matcher(value).matches()) {
            throw new BadRequestException("Invalid query parameter type");
        }
        return new BigInteger(value).max(BigInteger.valueOf(MIN_TIMEOUT_MS)).min(BigInteger.valueOf(MAX_TIMEOUT_MS)).longValue();
    }

    /**
     * Waits until the session is complete or {@code timeoutMs} has passed, whichever is first. The
     * moment of completion is known when the session is created, so the wait is a sleep until
     * that moment on a virtual thread: no polling, and an answer at the moment the session completes.
     * {@link #releasePolls()} ends the wait early; the answer is then the state at that moment.
     *
     * @return the status view, or {@code null} if no session of this type has the id (caller returns 404)
     */
    public SessionStatusView awaitStatus(SessionType type, String sessionId, long timeoutMs) {
        Session session = store.find(sessionId).filter(s -> s.type() == type).orElse(null);
        if (session == null) {
            return null;
        }
        Instant deadline = Instant.now().plusMillis(timeoutMs);
        Instant until = session.completeAt().isBefore(deadline) ? session.completeAt() : deadline;
        openPolls.incrementAndGet();
        try {
            // Re-read the clock after every sleep: a wait that ends a fraction of a millisecond early
            // would answer RUNNING for a session that completes in that same instant.
            for (Duration left = Duration.between(Instant.now(), until); left.isPositive();
                 left = Duration.between(Instant.now(), until)) {
                if (pollsReleased.await(left.toNanos(), TimeUnit.NANOSECONDS)) {
                    break;
                }
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } finally {
            openPolls.decrementAndGet();
        }
        return session.isComplete(Instant.now())
                ? SessionStatusView.complete(session, Trace.time(), Trace.id())
                : SessionStatusView.running(Trace.time(), Trace.id());
    }

    /** The number of status polls held open now: those of a session that exists, until they are answered. */
    public int openPolls() {
        return openPolls.get();
    }

    /**
     * Ends the wait of every open status poll, and of every later one: each answers at once with the
     * state its session is in, {@code RUNNING} unless it has completed. For the stop of the mock, when
     * the time for open requests is up ({@code GracefulStop}).
     */
    public void releasePolls() {
        pollsReleased.countDown();
    }

    private CertAndKey leaf(OutcomeEngine.Resolution resolution, LeafType type) {
        return certificates.forIdentity(resolution.ca(), resolution.country(), resolution.nationalIdentityNumber(), type,
                new PersonName(resolution.givenName(), resolution.surname()));
    }

    /** The UUID is case-sensitive, the name is not (documentation 2.1, 2.2). */
    private void authorize(String relyingPartyUuid, String relyingPartyName) {
        if (!config.relyingPartyUuid().equals(relyingPartyUuid)
                || !config.relyingPartyName().equalsIgnoreCase(relyingPartyName)) {
            throw new UnauthorizedException("Failed to authorize user");
        }
    }
}
