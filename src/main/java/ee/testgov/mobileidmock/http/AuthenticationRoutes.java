package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.config.MockConfig;
import ee.testgov.mobileidmock.dto.SessionRequest;
import ee.testgov.mobileidmock.dto.SessionResponse;
import ee.testgov.mobileidmock.session.SessionService;
import ee.testgov.mobileidmock.session.SessionType;
import io.javalin.config.RoutesConfig;
import io.javalin.http.Context;
import io.javalin.openapi.HttpMethod;
import io.javalin.openapi.OpenApi;
import io.javalin.openapi.OpenApiContent;
import io.javalin.openapi.OpenApiRequestBody;
import io.javalin.openapi.OpenApiResponse;

/**
 * Authentication init. A successful session carries a signature over the submitted hash, made with the
 * user's authentication key, and the authentication certificate.
 */
public final class AuthenticationRoutes {

    private AuthenticationRoutes() {
    }

    public static void register(RoutesConfig routes, SessionService sessions) {
        routes.post(MockConfig.BASE_PATH + "/authentication", ctx -> authenticate(ctx, sessions));
    }

    @OpenApi(summary = "Start authentication", tags = "Authentication",
            path = "/mid-api/authentication", methods = HttpMethod.POST,
            requestBody = @OpenApiRequestBody(content = @OpenApiContent(from = SessionRequest.class)),
            responses = {
                    @OpenApiResponse(status = "200", content = @OpenApiContent(from = SessionResponse.class)),
                    @OpenApiResponse(status = "400", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "401", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "500", content = @OpenApiContent(from = ApiError.class))
            })
    private static void authenticate(Context ctx, SessionService sessions) {
        Answers.json(new SessionResponse(sessions.initSession(SessionType.AUTHENTICATION, ctx.bodyAsClass(SessionRequest.class)))).send(ctx);
    }
}
