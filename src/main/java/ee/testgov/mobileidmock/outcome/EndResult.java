package ee.testgov.mobileidmock.outcome;

/** Session end results the mock can produce (MID REST {@code result} values of a {@code COMPLETE} session). */
public enum EndResult {
    OK,
    TIMEOUT,
    NOT_MID_CLIENT,
    USER_CANCELLED,
    SIGNATURE_HASH_MISMATCH,
    PHONE_ABSENT,
    DELIVERY_ERROR,
    SIM_ERROR
}
