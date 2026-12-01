package ee.testgov.mobileidmock.dto;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;

/** Parsed body of {@code POST /certificate} (unknown fields ignored). */
@JsonIgnoreProperties(ignoreUnknown = true)
public record CertificateRequest(
        String relyingPartyUUID,
        String relyingPartyName,
        String phoneNumber,
        String nationalIdentityNumber) {
}
