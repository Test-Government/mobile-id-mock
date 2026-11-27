package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.config.MockConfig;
import io.javalin.config.RoutesConfig;
import io.javalin.http.Context;
import io.javalin.openapi.HttpMethod;
import io.javalin.openapi.OpenApi;
import io.javalin.openapi.OpenApiContent;
import io.javalin.openapi.OpenApiResponse;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;

/**
 * The API version, as plain text. The mock answers with the version line of the DEMO service its
 * fixtures were last harvested from ({@code demo-version.txt}, written by the harvest): it says which
 * state of the real service the mock was compared with.
 */
public final class VersionRoutes {

    /** As the server sends it: it writes the charset in lower case whatever it is given. */
    private static final String CONTENT_TYPE = "text/plain;charset=utf-8";
    private static final String VERSION = read("/demo-version.txt");

    private VersionRoutes() {
    }

    public static void register(RoutesConfig routes) {
        routes.get(MockConfig.BASE_PATH + "/version", VersionRoutes::version);
        // HEAD is GET without the body, as HTTP defines it; so on every GET route of the mock.
        routes.head(MockConfig.BASE_PATH + "/version", VersionRoutes::version);
    }

    @OpenApi(summary = "Version of the DEMO service the mock was last compared with", tags = "Version",
            path = "/mid-api/version", methods = HttpMethod.GET,
            responses = @OpenApiResponse(status = "200", content = @OpenApiContent(from = String.class, mimeType = "text/plain")))
    private static void version(Context ctx) {
        ctx.contentType(CONTENT_TYPE).result(VERSION.getBytes(StandardCharsets.UTF_8));
    }

    private static String read(String resource) {
        try (InputStream in = VersionRoutes.class.getResourceAsStream(resource)) {
            if (in == null) {
                throw new IllegalStateException("Missing resource " + resource);
            }
            return new String(in.readAllBytes(), StandardCharsets.UTF_8).strip();
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }
}
