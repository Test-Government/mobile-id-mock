package ee.testgov.mobileidmock.demo

import java.security.GeneralSecurityException
import java.security.Signature
import java.security.cert.X509Certificate

/** What is kept of a signature instead of its bytes: its length and the scheme under which it verifies. */
class Crypto {

    static final String ECDSA = "ECDSA over the submitted hash itself, value r || s"
    static final String RSA = "RSA PKCS#1 v1.5 over the DigestInfo of the submitted hash"
    static final String NONE = "does not verify against the certificate of the case"

    private static final Map<String, List<Integer>> DIGEST_INFO_PREFIX = [
            SHA256: [0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20],
            SHA384: [0x30, 0x41, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02, 0x05, 0x00, 0x04, 0x30],
            SHA512: [0x30, 0x51, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x03, 0x05, 0x00, 0x04, 0x40]]

    /**
     * The facts of a signature value: its length in bytes and its scheme, found by verifying it with the
     * JDK's own algorithms (independent of the mock's signer) against the certificate that belongs to it:
     * for signing the one of the case's certificate request, for authentication the one in the same answer.
     */
    static Map signatureFacts(byte[] value, byte[] hash, String hashType, X509Certificate certificate) {
        [bytes: value.length, scheme: certificate == null ? NONE : scheme(value, hash, hashType, certificate)]
    }

    private static String scheme(byte[] value, byte[] hash, String hashType, X509Certificate certificate) {
        boolean rsa = certificate.publicKey.algorithm == "RSA"
        try {
            def verifier = Signature.getInstance(rsa ? "NONEwithRSA" : "NONEwithECDSAinP1363Format")
            verifier.initVerify(certificate.publicKey)
            verifier.update(rsa ? (DIGEST_INFO_PREFIX[hashType].collect { it as byte } + hash.toList()) as byte[] : hash)
            verifier.verify(value) ? (rsa ? RSA : ECDSA) : NONE
        } catch (GeneralSecurityException ignored) {
            NONE
        }
    }
}
