package ee.testgov.mobileidmock.pki;

import ee.testgov.mobileidmock.http.JsonBody;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.net.ConnectException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.cert.X509Certificate;
import java.time.Duration;
import java.util.Enumeration;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.locks.Lock;
import java.util.concurrent.locks.ReentrantLock;
import java.util.function.IntPredicate;

/**
 * {@link CertificateProvider} backed by the {@code ee-eid-test-pki} management API.
 *
 * <p>A leaf is the PKI's: the mock downloads its PKCS#12 (password {@code test}) and keeps the loaded
 * {@link CertAndKey} for the life of the process. Only when the PKI has no such leaf (404) does the mock
 * have it issued, and then both leaves of the identity in one call, since the PKI issues a leaf anew
 * every time it is asked and a second call would replace the certificates of the first. All of this
 * happens under one lock per identity (CA, country and code), so concurrent first uses of an identity
 * issue it once, and no request to the PKI is made while a map is being updated.
 *
 * <p>A leaf is asked for under the CA the provider was made with, unless the caller names another: the
 * PKI keeps its leaves per CA, so the same code under two CAs is two identities here.
 *
 * <p>The mock does not ask again for a leaf it holds. A PKI that lost its leaves (it keeps them in its
 * container) does not know the certificates this mock serves: restart the mock after the PKI.
 */
public final class EidTestPkiCertificateProvider implements CertificateProvider {

    private static final String P12_PASSWORD = "test";

    private final String baseUrl;
    private final String ownCa;
    private final Duration timeout;
    private final HttpClient http;
    private final PkiRequests requests;
    private final Map<String, CertAndKey> leaves = new ConcurrentHashMap<>();
    private final Map<String, Lock> identityLocks = new ConcurrentHashMap<>();

    /**
     * @param ca      the issuing CA of a leaf whose caller names none
     * @param timeout for connecting to the PKI and, separately, for each of its answers
     */
    public EidTestPkiCertificateProvider(String baseUrl, String ca, Duration timeout) {
        this(baseUrl, ca, timeout, PkiRequests.NONE);
    }

    /** @param requests is told of every request to the PKI, its outcome and how long it took */
    public EidTestPkiCertificateProvider(String baseUrl, String ca, Duration timeout, PkiRequests requests) {
        this.requests = requests;
        this.baseUrl = baseUrl.endsWith("/") ? baseUrl.substring(0, baseUrl.length() - 1) : baseUrl;
        this.ownCa = ca;
        this.timeout = timeout;
        this.http = HttpClient.newBuilder().connectTimeout(timeout).build();
    }

    @Override
    public CertAndKey forIdentity(String namedCa, String country, String nationalIdentityNumber, LeafType type, PersonName name) {
        String ca = namedCa == null ? ownCa : namedCa;
        // The PKI keeps a distinct leaf per CA and per country for the same code, so both are part of the identity.
        String identity = ca + "/" + country + "/" + nationalIdentityNumber;
        CertAndKey leaf = leaves.get(key(identity, type));
        if (leaf != null) {
            return leaf;
        }
        Lock lock = identityLocks.computeIfAbsent(identity, _ -> new ReentrantLock());
        lock.lock();
        try {
            leaf = leaves.get(key(identity, type));
            if (leaf != null) {
                return leaf;
            }
            byte[] p12 = fetchP12(ca, country, nationalIdentityNumber, type);
            if (p12 == null) {
                issueBoth(ca, country, nationalIdentityNumber, name);
                // The issue replaced whatever leaf of this identity the PKI had, so none that is held is current.
                for (LeafType each : LeafType.values()) {
                    leaves.remove(key(identity, each));
                }
                p12 = fetchP12(ca, country, nationalIdentityNumber, type);
                if (p12 == null) {
                    throw new PkiException("ee-eid-test-pki at " + baseUrl + " issued a leaf under " + ca
                            + " and then answered 404 to its PKCS#12");
                }
            }
            leaf = load(p12);
            leaves.put(key(identity, type), leaf);
            return leaf;
        } finally {
            lock.unlock();
        }
    }

    private static String key(String identity, LeafType type) {
        return identity + "/" + type.path();
    }

    private void issueBoth(String ca, String country, String code, PersonName name) {
        String body = JsonBody.object()
                .string("code", code)
                .string("surname", name.surname())
                .string("given", name.givenName())
                .string("type", "both")
                .text();
        String path = "/cas/" + ca + "/leaves";
        HttpRequest request = HttpRequest.newBuilder(URI.create(baseUrl + path + "?country=" + country))
                .timeout(timeout)
                .header("Content-Type", "application/json")
                .header("Accept", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8))
                .build();
        HttpResponse<String> response = send(request, "POST " + path, HttpResponse.BodyHandlers.ofString(),
                PkiRequests.ISSUE, status -> status == 201);
        if (response.statusCode() == 404) {
            throw new PkiException("ee-eid-test-pki at " + baseUrl + " has no issuing CA " + ca);
        }
        if (response.statusCode() != 201) {
            throw new PkiException("ee-eid-test-pki at " + baseUrl + " answered HTTP " + response.statusCode()
                    + " to POST " + path + SEE_ITS_LOG);
        }
    }

    /** The PKCS#12 of a leaf, or {@code null} when the PKI answers 404: it has no such leaf, or no such CA. */
    private byte[] fetchP12(String ca, String country, String code, LeafType type) {
        // The identity number stays out of what is logged: the path is described without it.
        String described = "GET /cas/" + ca + "/leaves/{code}/" + type.path() + ".p12";
        URI uri = URI.create(baseUrl + "/cas/" + ca + "/leaves/" + code + "/" + type.path()
                + ".p12?password=" + P12_PASSWORD + "&country=" + country);
        HttpResponse<byte[]> response = send(HttpRequest.newBuilder(uri).timeout(timeout).GET().build(), described,
                HttpResponse.BodyHandlers.ofByteArray(), PkiRequests.FETCH, status -> status == 200 || status == 404);
        if (response.statusCode() == 404) {
            return null;
        }
        if (response.statusCode() != 200) {
            throw new PkiException("ee-eid-test-pki at " + baseUrl + " answered HTTP " + response.statusCode()
                    + " to " + described + SEE_ITS_LOG);
        }
        return response.body();
    }

    private static CertAndKey load(byte[] p12) {
        try {
            KeyStore keyStore = KeyStore.getInstance("PKCS12");
            keyStore.load(new ByteArrayInputStream(p12), P12_PASSWORD.toCharArray());
            String alias = firstKeyAlias(keyStore);
            PrivateKey privateKey = (PrivateKey) keyStore.getKey(alias, P12_PASSWORD.toCharArray());
            X509Certificate certificate = (X509Certificate) keyStore.getCertificate(alias);
            return new CertAndKey(certificate, privateKey);
        } catch (GeneralSecurityException | IOException e) {
            throw new PkiException("ee-eid-test-pki answered a PKCS#12 that cannot be loaded", e);
        }
    }

    private static String firstKeyAlias(KeyStore keyStore) throws GeneralSecurityException {
        Enumeration<String> aliases = keyStore.aliases();
        while (aliases.hasMoreElements()) {
            String alias = aliases.nextElement();
            if (keyStore.isKeyEntry(alias)) {
                return alias;
            }
        }
        throw new PkiException("ee-eid-test-pki answered a PKCS#12 without a key");
    }

    /**
     * In place of what the PKI said: its answer to a request that carried an identity number and a name
     * may repeat either, the message of a failure is logged, and the mock's log has neither.
     */
    private static final String SEE_ITS_LOG = " (the PKI's own log has the reason)";

    /**
     * @param operation what the request is to {@link PkiRequests}
     * @param expected  the statuses the mock goes on with: any other answer is counted as an error
     */
    private <T> HttpResponse<T> send(HttpRequest request, String described, HttpResponse.BodyHandler<T> handler,
                                     String operation, IntPredicate expected) {
        long started = System.nanoTime();
        String outcome = PkiRequests.ERROR;
        try {
            HttpResponse<T> response = http.send(request, handler);
            if (expected.test(response.statusCode())) {
                outcome = PkiRequests.SUCCESS;
            }
            return response;
        } catch (HttpTimeoutException e) {
            outcome = PkiRequests.TIMEOUT;
            throw new PkiException("ee-eid-test-pki at " + baseUrl + " did not answer " + described + " within "
                    + timeout.toMillis() + " ms", e);
        } catch (ConnectException e) {
            throw new PkiException("ee-eid-test-pki is unreachable at " + baseUrl + " (" + described + ")", e);
        } catch (IOException e) {
            throw new PkiException("ee-eid-test-pki at " + baseUrl + " failed " + described + ": " + e, e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new PkiException("interrupted while waiting for ee-eid-test-pki at " + baseUrl + " (" + described + ")", e);
        } finally {
            requests.requested(operation, outcome, System.nanoTime() - started);
        }
    }
}
