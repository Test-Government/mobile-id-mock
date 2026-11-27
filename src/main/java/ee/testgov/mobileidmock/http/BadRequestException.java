package ee.testgov.mobileidmock.http;

import java.io.Serial;

/**
 * Raised for a request the caller has to correct: a body that cannot be read, a member that fails a
 * check, a query parameter of the wrong type. Mapped to HTTP 400 with the message as {@code error}, so a
 * message is always one written for the caller. Nothing else becomes a 400.
 */
public final class BadRequestException extends RuntimeException {

    @Serial
    private static final long serialVersionUID = 1L;

    public BadRequestException(String message) {
        super(message);
    }
}
