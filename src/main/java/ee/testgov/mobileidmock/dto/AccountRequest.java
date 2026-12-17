package ee.testgov.mobileidmock.dto;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;
import ee.testgov.mobileidmock.outcome.EndResult;
import io.javalin.openapi.OpenApiPropertyType;
import io.javalin.openapi.OpenApiRequired;

/**
 * Parsed body of {@code PUT /admin/accounts/{nationalIdentityNumber}/{phoneNumber}} (unknown fields
 * ignored): the session result of the account, the name its certificates are issued under, and the
 * PKI's name of the CA that issues them, where it is not the one the mock is configured with.
 * {@code endResult} is read as text so that the route words the refusal of a value that is none of
 * {@link EndResult}; the OpenAPI document describes it as that enum.
 */
@JsonIgnoreProperties(ignoreUnknown = true)
public record AccountRequest(
        @OpenApiRequired @OpenApiPropertyType(definedBy = EndResult.class) String endResult,
        String givenName,
        String surname,
        String ca) {
}
