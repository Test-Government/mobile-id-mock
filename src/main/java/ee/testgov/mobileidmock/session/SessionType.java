package ee.testgov.mobileidmock.session;

/** Which MID REST flow created the session. Each is polled under its own path and only authentication returns a certificate. */
public enum SessionType {
    AUTHENTICATION,
    SIGNATURE;

    /** Path segment of the flow ({@code authentication} / {@code signature}). */
    public String path() {
        return name().toLowerCase(java.util.Locale.ROOT);
    }
}
