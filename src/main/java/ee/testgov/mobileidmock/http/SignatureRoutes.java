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

/** Signing init. A successful session carries a signature over the submitted hash, made with the user's signing key. */
public final class SignatureRoutes {

    private SignatureRoutes() {
    }

    public static void register(RoutesConfig routes, SessionService sessions) {
        routes.post(MockConfig.BASE_PATH + "/signature", ctx -> sign(ctx, sessions));
    }

    @OpenApi(summary = "Start signing", tags = "Signature",
            path = "/mid-api/signature", methods = HttpMethod.POST,
            requestBody = @OpenApiRequestBody(content = @OpenApiContent(from = SessionRequest.class)),
            responses = {
                    @OpenApiResponse(status = "200", content = @OpenApiContent(from = SessionResponse.class)),
                    @OpenApiResponse(status = "400", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "401", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "500", content = @OpenApiContent(from = ApiError.class))
            })
    private static void sign(Context ctx, SessionService sessions) {
        Answers.json(new SessionResponse(sessions.initSession(SessionType.SIGNATURE, ctx.bodyAsClass(SessionRequest.class)))).send(ctx);
    }
}
