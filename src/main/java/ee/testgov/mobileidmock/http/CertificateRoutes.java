package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.config.MockConfig;
import ee.testgov.mobileidmock.dto.CertificateRequest;
import ee.testgov.mobileidmock.dto.CertificateResponse;
import ee.testgov.mobileidmock.session.SessionService;
import io.javalin.config.RoutesConfig;
import io.javalin.http.Context;
import io.javalin.openapi.HttpMethod;
import io.javalin.openapi.OpenApi;
import io.javalin.openapi.OpenApiContent;
import io.javalin.openapi.OpenApiRequestBody;
import io.javalin.openapi.OpenApiResponse;

/** Synchronous certificate request: the user's signing certificate, without creating a session. */
public final class CertificateRoutes {

    private CertificateRoutes() {
    }

    public static void register(RoutesConfig routes, SessionService sessions) {
        routes.post(MockConfig.BASE_PATH + "/certificate", ctx -> certificate(ctx, sessions));
    }

    @OpenApi(summary = "Get the signing certificate of a user", tags = "Certificate",
            path = "/mid-api/certificate", methods = HttpMethod.POST,
            requestBody = @OpenApiRequestBody(content = @OpenApiContent(from = CertificateRequest.class)),
            responses = {
                    @OpenApiResponse(status = "200", content = @OpenApiContent(from = CertificateResponse.class)),
                    @OpenApiResponse(status = "400", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "401", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "500", content = @OpenApiContent(from = ApiError.class))
            })
    private static void certificate(Context ctx, SessionService sessions) {
        Answers.json(sessions.certificate(ctx.bodyAsClass(CertificateRequest.class))).send(ctx);
    }
}
