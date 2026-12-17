package ee.testgov.mobileidmock.pki;

/**
 * Supplies the certificate and private key for an identity. The only seam that touches the PKI.
 */
public interface CertificateProvider {

    /**
     * @param ca                     the issuing CA to have the leaf from, by the name the PKI has for
     *                               it, or {@code null} for the provider's own
     * @param country                two-letter country of the identity ({@code EE}, {@code LT})
     * @param nationalIdentityNumber the personal code, digits only
     */
    CertAndKey forIdentity(String ca, String country, String nationalIdentityNumber, LeafType type, PersonName name);

    /** The leaf from the provider's own CA. */
    default CertAndKey forIdentity(String country, String nationalIdentityNumber, LeafType type, PersonName name) {
        return forIdentity(null, country, nationalIdentityNumber, type, name);
    }
}
