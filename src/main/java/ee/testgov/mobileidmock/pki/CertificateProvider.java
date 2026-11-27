package ee.testgov.mobileidmock.pki;

/**
 * Supplies the certificate and private key for an identity. The only seam that touches the PKI.
 */
public interface CertificateProvider {

    /**
     * @param country                two-letter country of the identity ({@code EE}, {@code LT})
     * @param nationalIdentityNumber the personal code, digits only
     */
    CertAndKey forIdentity(String country, String nationalIdentityNumber, LeafType type, PersonName name);
}
