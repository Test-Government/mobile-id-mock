package ee.testgov.mobileidmock.pki;

/**
 * The subject name to issue a leaf under: given name + surname. Passed to the {@link CertificateProvider}
 * so issued certs carry the name of the account.
 */
public record PersonName(String givenName, String surname) {
}
