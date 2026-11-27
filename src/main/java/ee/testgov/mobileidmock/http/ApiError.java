package ee.testgov.mobileidmock.http;

/** Error body of every non-200 answer: {@code {error, time, traceId}}. */
public record ApiError(String error, String time, String traceId) {

    public static ApiError of(String error) {
        return new ApiError(error, Trace.time(), Trace.id());
    }
}
