package ee.testgov.mobileidmock.dto;

/** Body of {@code POST /certificate}: {@code result} is {@code OK} (with {@code cert}, Base64 DER) or {@code NOT_FOUND}. */
public record CertificateResponse(String result, String cert, String time, String traceId) {
}
