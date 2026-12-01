package ee.testgov.mobileidmock.pki;

import java.security.PrivateKey;
import java.security.cert.CertificateEncodingException;
import java.security.cert.X509Certificate;
import java.util.Base64;

/** A leaf certificate with its private key. */
public record CertAndKey(X509Certificate certificate, PrivateKey privateKey) {

    /** The certificate as Base64-encoded DER, as returned in {@code cert}. */
    public String certificateBase64() {
        try {
            return Base64.getEncoder().encodeToString(certificate.getEncoded());
        } catch (CertificateEncodingException e) {
            throw new IllegalStateException("Failed to encode certificate", e);
        }
    }
}
