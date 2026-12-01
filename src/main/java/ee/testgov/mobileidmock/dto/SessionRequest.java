package ee.testgov.mobileidmock.dto;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;

/**
 * Parsed body of {@code POST /signature} and {@code POST /authentication}: the two requests carry the
 * same fields (unknown fields ignored).
 */
@JsonIgnoreProperties(ignoreUnknown = true)
public record SessionRequest(
        String relyingPartyUUID,
        String relyingPartyName,
        String phoneNumber,
        String nationalIdentityNumber,
        String hash,
        String hashType,
        String language,
        String displayText,
        String displayTextFormat) {
}
