package ee.testgov.mobileidmock.pki;

import java.io.Serial;

/**
 * Raised when ee-eid-test-pki cannot supply a leaf: it is unreachable, does not answer in time, has no
 * such issuing CA, or answers something else than a leaf. The message says which, for the log; the
 * caller of the mock gets HTTP 500 with the fixed error message.
 */
public final class PkiException extends RuntimeException {

    @Serial
    private static final long serialVersionUID = 1L;

    public PkiException(String message) {
        super(message);
    }

    public PkiException(String message, Throwable cause) {
        super(message, cause);
    }
}
