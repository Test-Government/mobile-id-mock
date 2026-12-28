package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.config.MockConfig;
import io.javalin.config.RoutesConfig;
import io.javalin.http.Context;
import io.javalin.openapi.HttpMethod;
import io.javalin.openapi.OpenApi;
import io.javalin.openapi.OpenApiContent;
import io.javalin.openapi.OpenApiResponse;
import org.eclipse.jetty.ee10.servlet.ServletApiResponse;
import org.eclipse.jetty.http.HttpHeader;
import org.eclipse.jetty.server.Response;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;

/**
 * The API version, as plain text. The mock answers in the form of DEMO's version line with values of
 * its own: the week and the minute it was built in ({@code mock-version.txt}, written by the build).
 * DEMO's numbers change with every deployment of SK's, so the form is what is compared.
 */
public final class VersionRoutes {

    /** As DEMO sends it (fixture {@code version}). */
    private static final String CONTENT_TYPE = "text/plain;charset=UTF-8";
    private static final String VERSION = read("/mock-version.txt");

    private VersionRoutes() {
    }

    public static void register(RoutesConfig routes) {
        routes.get(MockConfig.BASE_PATH + "/version", VersionRoutes::version);
        // HEAD is GET without the body, as HTTP defines it; so on every GET route of the mock.
        routes.head(MockConfig.BASE_PATH + "/version", VersionRoutes::version);
    }

    @OpenApi(summary = "Version line in the form of the DEMO service's, with the week and the time of the mock's build", tags = "Version",
            path = "/mid-api/version", methods = HttpMethod.GET,
            responses = @OpenApiResponse(status = "200", content = @OpenApiContent(from = String.class, mimeType = "text/plain")))
    private static void version(Context ctx) {
        // Jetty's servlet layer writes a charset it knows in lower case, whether the content type is set
        // or put as a header. DEMO writes UTF-8 in upper case, so the header is also put on the response
        // underneath that layer. On another server the lower-case form goes out and WireFormatSpec fails.
        ctx.contentType(CONTENT_TYPE);
        if (ctx.res() instanceof ServletApiResponse servlet && servlet.getResponse() instanceof Response.Wrapper wrapper) {
            wrapper.getWrapped().getHeaders().put(HttpHeader.CONTENT_TYPE, CONTENT_TYPE);
        }
        ctx.result(VERSION.getBytes(StandardCharsets.UTF_8));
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
