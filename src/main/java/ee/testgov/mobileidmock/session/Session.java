package ee.testgov.mobileidmock.session;

import ee.testgov.mobileidmock.dto.SessionSignature;

import java.time.Instant;

/**
 * A Mobile-ID session. Everything about it is decided when it is created: it is {@code RUNNING} until
 * {@link #completeAt} and {@code COMPLETE} with {@link #endResult} after. {@code signature} is set for
 * an {@code OK} result, {@code cert} (Base64 DER) for an {@code OK} authentication only.
 */
public record Session(String sessionId, SessionType type, Instant completeAt, String endResult,
                      SessionSignature signature, String cert) {

    public boolean isComplete(Instant now) {
        return !now.isBefore(completeAt);
    }
}
