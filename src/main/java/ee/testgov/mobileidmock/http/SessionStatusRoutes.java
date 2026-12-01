package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.config.MockConfig;
import ee.testgov.mobileidmock.session.SessionService;
import ee.testgov.mobileidmock.session.SessionStatusView;
import ee.testgov.mobileidmock.session.SessionType;
import io.javalin.config.RoutesConfig;
import io.javalin.http.Context;
import io.javalin.openapi.HttpMethod;
import io.javalin.openapi.OpenApi;
import io.javalin.openapi.OpenApiContent;
import io.javalin.openapi.OpenApiParam;
import io.javalin.openapi.OpenApiResponse;

/**
 * Long-poll session status endpoints, one per flow. Each returns {@code RUNNING} until the session
 * completes (or {@code timeoutMs} elapses), then {@code COMPLETE}; an unknown session, or one of the
 * other flow, yields 404.
 */
public final class SessionStatusRoutes {

    private SessionStatusRoutes() {
    }

    public static void register(RoutesConfig routes, SessionService sessions) {
        String signature = MockConfig.BASE_PATH + "/signature/session/{sessionId}";
        String authentication = MockConfig.BASE_PATH + "/authentication/session/{sessionId}";
        routes.get(signature, ctx -> signatureStatus(ctx, sessions));
        routes.get(authentication, ctx -> authenticationStatus(ctx, sessions));
        // HEAD is GET without the body, as HTTP defines it: the same handler, and the server leaves the body out.
        routes.head(signature, ctx -> signatureStatus(ctx, sessions));
        routes.head(authentication, ctx -> authenticationStatus(ctx, sessions));
    }

    @OpenApi(summary = "Get signing session status", tags = "Signature",
            path = "/mid-api/signature/session/{sessionId}", methods = HttpMethod.GET,
            pathParams = @OpenApiParam(name = "sessionId", required = true),
            queryParams = @OpenApiParam(name = "timeoutMs"),
            responses = {
                    @OpenApiResponse(status = "200", content = @OpenApiContent(from = SessionStatusView.class)),
                    @OpenApiResponse(status = "400", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "404", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "500", content = @OpenApiContent(from = ApiError.class))
            })
    private static void signatureStatus(Context ctx, SessionService sessions) {
        status(ctx, sessions, SessionType.SIGNATURE);
    }

    @OpenApi(summary = "Get authentication session status", tags = "Authentication",
            path = "/mid-api/authentication/session/{sessionId}", methods = HttpMethod.GET,
            pathParams = @OpenApiParam(name = "sessionId", required = true),
            queryParams = @OpenApiParam(name = "timeoutMs"),
            responses = {
                    @OpenApiResponse(status = "200", content = @OpenApiContent(from = SessionStatusView.class)),
                    @OpenApiResponse(status = "400", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "404", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "500", content = @OpenApiContent(from = ApiError.class))
            })
    private static void authenticationStatus(Context ctx, SessionService sessions) {
        status(ctx, sessions, SessionType.AUTHENTICATION);
    }

    private static void status(Context ctx, SessionService sessions, SessionType type) {
        long timeoutMs = SessionService.clampTimeout(ctx.queryParam("timeoutMs"));
        SessionStatusView view = sessions.awaitStatus(type, ctx.pathParam("sessionId"), timeoutMs);
        if (view == null) {
            Answers.json(ApiError.of("Session does not exist")).send(ctx.status(404));
            return;
        }
        Answers.json(view).send(ctx);
    }
}
