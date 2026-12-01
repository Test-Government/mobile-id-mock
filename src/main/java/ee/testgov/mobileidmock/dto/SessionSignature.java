package ee.testgov.mobileidmock.dto;

/**
 * The {@code signature} block of a completed session: the algorithm name
 * ({@code SHA256WithECEncryption}, {@code SHA512WithRSAEncryption}, ...) and the Base64 value.
 */
public record SessionSignature(String algorithm, String value) {
}
