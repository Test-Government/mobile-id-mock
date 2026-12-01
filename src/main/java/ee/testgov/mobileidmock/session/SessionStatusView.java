package ee.testgov.mobileidmock.session;

import ee.testgov.mobileidmock.dto.SessionSignature;

/**
 * Body of {@code GET /signature/session/{id}} and {@code GET /authentication/session/{id}}. While
 * running only {@code state} is set; on completion {@code result}, and for {@code OK} the signature
 * (and the certificate, for authentication). A member without a value is absent from the answer
 * ({@link ee.testgov.mobileidmock.http.Answers}).
 */
public record SessionStatusView(
        String state,
        String result,
        SessionSignature signature,
        String cert,
        String time,
        String traceId) {

    public static SessionStatusView running(String time, String traceId) {
        return new SessionStatusView("RUNNING", null, null, null, time, traceId);
    }

    public static SessionStatusView complete(Session session, String time, String traceId) {
        return new SessionStatusView("COMPLETE", session.endResult(), session.signature(), session.cert(),
                time, traceId);
    }
}
