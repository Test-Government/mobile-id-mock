package ee.testgov.mobileidmock.http;

import java.io.Serial;

/** Raised when the relying party UUID and name are not the configured pair; mapped to HTTP 401. */
public final class UnauthorizedException extends RuntimeException {

    @Serial
    private static final long serialVersionUID = 1L;

    public UnauthorizedException(String message) {
        super(message);
    }
}
