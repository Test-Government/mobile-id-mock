package ee.testgov.mobileidmock.dto;

/** Body of a session init: field name matches the real service ({@code sessionID}). */
public record SessionResponse(String sessionID) {
}
