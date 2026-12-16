package ee.testgov.mobileidmock;

import ee.testgov.mobileidmock.config.MockConfig;
import ee.testgov.mobileidmock.http.AdminRoutes;
import ee.testgov.mobileidmock.http.Answers;
import ee.testgov.mobileidmock.http.ApiError;
import ee.testgov.mobileidmock.http.AuthenticationRoutes;
import ee.testgov.mobileidmock.http.BadRequestException;
import ee.testgov.mobileidmock.http.CertificateRoutes;
import ee.testgov.mobileidmock.http.GracefulStop;
import ee.testgov.mobileidmock.http.JsonBody;
import ee.testgov.mobileidmock.http.OpenRequests;
import ee.testgov.mobileidmock.http.RequestJson;
import ee.testgov.mobileidmock.http.SessionStatusRoutes;
import ee.testgov.mobileidmock.http.SignatureRoutes;
import ee.testgov.mobileidmock.http.UnauthorizedException;
import ee.testgov.mobileidmock.http.VersionRoutes;
import ee.testgov.mobileidmock.metrics.MockMetrics;
import ee.testgov.mobileidmock.outcome.OutcomeEngine;
import ee.testgov.mobileidmock.outcome.TestAccounts;
import ee.testgov.mobileidmock.pki.CertificateProvider;
import ee.testgov.mobileidmock.pki.EidTestPkiCertificateProvider;
import ee.testgov.mobileidmock.pki.PkiException;
import ee.testgov.mobileidmock.session.InMemorySessionStore;
import ee.testgov.mobileidmock.session.SessionService;
import ee.testgov.mobileidmock.signature.Signer;
import io.javalin.Javalin;
import io.javalin.compression.CompressionStrategy;
import io.javalin.http.Context;
import io.javalin.http.HttpStatus;
import io.javalin.openapi.HttpMethod;
import io.javalin.openapi.OpenApi;
import io.javalin.openapi.OpenApiContent;
import io.javalin.openapi.OpenApiResponse;
import io.javalin.openapi.plugin.OpenApiPlugin;
import io.javalin.openapi.plugin.swagger.SwaggerPlugin;
import org.eclipse.jetty.server.Server;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.util.concurrent.atomic.AtomicReference;

/**
 * Entry point for the Mobile-ID REST mock service.
 */
public final class Application {

    private static final Logger log = LoggerFactory.getLogger(Application.class);

    /**
     * The {@code error} of every 500 and of a path that is no route. Both are the mock's own wording:
     * no fixture holds what DEMO says in either case.
     */
    static final String INTERNAL_ERROR = "Internal error";
    static final String NOT_FOUND = "Not found";

    private Application() {
    }

    static void main() {
        MockConfig config = MockConfig.fromEnv();
        Javalin app;
        try {
            app = create(config);
        } catch (AccountsFile.RefusedException e) {
            // A mock with some of its accounts fails tests far from the cause: it does not start.
            log.error("Not started: {}", e.getMessage());
            System.exit(1);
            return;
        }
        // SIGTERM and SIGINT: stop() lets the open requests finish first (GracefulStop).
        Runtime.getRuntime().addShutdownHook(new Thread(app::stop, "stop"));
        app.start(config.port());

        log.info("mobile-id-mock listening on :{} serving MID REST under {}", config.port(), MockConfig.BASE_PATH);
        log.info("Relying party: {} ({})", config.relyingPartyName(), config.relyingPartyUuid());
        log.info("Using ee-eid-test-pki at {}, CA {}, timeout {} ms", config.pkiBaseUrl(), config.pkiCa(), config.pkiTimeout().toMillis());
        log.info("When stopped, open requests have {} ms to finish", config.stopTimeout().toMillis());
    }

    /**
     * Builds the Javalin application without starting it, so tests can drive it on a random port.
     * Its {@code stop()} is the graceful one: {@link GracefulStop} runs before the server stops.
     *
     * @throws AccountsFile.RefusedException if the configuration names an accounts file that cannot be used
     */
    public static Javalin create(MockConfig config) {
        TestAccounts accounts = accounts(config);
        MockMetrics metrics = new MockMetrics();
        return create(config, accounts, new EidTestPkiCertificateProvider(config.pkiBaseUrl(), config.pkiCa(), config.pkiTimeout(), metrics), metrics);
    }

    /** Overload allowing a substitute {@link CertificateProvider} (used by tests). */
    public static Javalin create(MockConfig config, CertificateProvider certificateProvider) {
        TestAccounts accounts = accounts(config);
        return create(config, accounts, certificateProvider, new MockMetrics());
    }

    /** Read before anything is built that would have to be closed: a file that is refused leaves nothing behind. */
    private static TestAccounts accounts(MockConfig config) {
        return config.accountsFile().isBlank() ? new TestAccounts() : AccountsFile.read(config.accountsFile());
    }

    private static Javalin create(MockConfig config, TestAccounts accounts, CertificateProvider certificateProvider, MockMetrics metrics) {
        InMemorySessionStore store = new InMemorySessionStore(config.sessionTtl());
        SessionService sessions = new SessionService(store, config,
                new OutcomeEngine(accounts), certificateProvider, new Signer());
        metrics.sessionsLive(store, InMemorySessionStore::live);
        metrics.sessionsEvicted(store, InMemorySessionStore::evicted);
        metrics.statusPollsOpen(sessions, SessionService::openPolls);

        OpenRequests openRequests = new OpenRequests();
        AtomicReference<Server> jettyServer = new AtomicReference<>();

        return Javalin.create(cfg -> {
            // The count of open requests stands in front of everything else the server does; the
            // framework puts its own handler inside it.
            cfg.jetty.modifyServer(jetty -> {
                jetty.setHandler(openRequests);
                jettyServer.set(jetty);
            });
            cfg.events.serverStopping(() -> GracefulStop.run(jettyServer.get(), openRequests, sessions, config.stopTimeout()));
            cfg.events.serverStopped(metrics::close);

            cfg.startup.showJavalinBanner = false;
            cfg.startup.showOldJavalinVersionWarning = false;
            cfg.concurrency.useVirtualThreads = true;
            // Reads request bodies only: every answer is written member by member (Answers, JsonBody).
            cfg.jsonMapper(new RequestJson());
            cfg.http.prefer405over404 = true;
            // An answer is its bytes, whatever the caller accepts: no Content-Encoding.
            cfg.http.compressionStrategy = CompressionStrategy.NONE;

            // Access log and request metrics: one line and one observation per interaction, keyed by
            // matched route template rather than the concrete path, so a session id never repeats in
            // either. A scrape is neither logged nor counted: it is not traffic of the mock, and it
            // would be the steadiest line of both.
            cfg.requestLogger.http((ctx, ms) -> {
                String route = matchedRoute(ctx);
                if (MockMetrics.PATH.equals(route)) {
                    return;
                }
                // The method of the request line: Javalin's own reads X-HTTP-Method-Override first.
                metrics.request(ctx.req().getMethod(), route == null ? MockMetrics.NO_ROUTE : route, ctx.statusCode(), ms);
                log.info("{} {} -> {} ({} ms)", ctx.method(), route == null ? ctx.path() : route, ctx.statusCode(), Math.round(ms));
            });

            // A configured port of 0 means "bind a random free port" (used by tests); document the
            // default port instead so the served/exported spec never advertises http://localhost:0.
            int docPort = config.port() == 0 ? MockConfig.defaults().port() : config.port();
            cfg.registerPlugin(new OpenApiPlugin(openApi -> openApi
                    .withDocumentationPath("/openapi.json")
                    .withDefinitionConfiguration((_, definition) -> definition
                            .info(info -> info
                                    .title("mobile-id-mock")
                                    .version("0.1.0")
                                    .description("Mock of the Mobile-ID (MID) REST API. Every answer that is not 200 has the error body: "
                                            + "also the 404 of a path that is not listed here and the 405 of a listed path with another method."))
                            .server(server -> server.url("http://localhost:" + docPort)))));
            cfg.registerPlugin(new SwaggerPlugin(swagger -> swagger
                    .withUiPath("/docs")
                    .withDocumentationPath("/openapi.json")));

            // DEMO closes the connection after a 400, and after no other answer the fixtures hold.
            cfg.routes.exception(BadRequestException.class,
                    (e, ctx) -> Answers.json(ApiError.of(e.getMessage())).send(ctx.status(400).header("Connection", "close")));
            cfg.routes.exception(UnauthorizedException.class,
                    (e, ctx) -> Answers.json(ApiError.of(e.getMessage())).send(ctx.status(401)));
            // The PKI not supplying a leaf: one line that says why.
            cfg.routes.exception(PkiException.class, (e, ctx) -> {
                log.error("{} {} failed: {}", ctx.method(), route(ctx), e.getMessage());
                Answers.json(ApiError.of(INTERNAL_ERROR)).send(ctx.status(500));
            });
            // Anything else is the mock's own fault: the cause goes to the log and never to the caller.
            cfg.routes.exception(Exception.class, (e, ctx) -> {
                log.error("{} {} failed", ctx.method(), route(ctx), e);
                Answers.json(ApiError.of(INTERNAL_ERROR)).send(ctx.status(500));
            });

            // What the web framework refuses by itself has its own body, so every such status gets the
            // error body here: a path that is no route (404), a method a route does not have (405), a
            // body larger than the server reads (413), and whatever else it may come up with. An answer
            // a route wrote itself (the 404 of an unknown session) is left as it is.
            for (HttpStatus status : HttpStatus.values()) {
                if (status.getCode() >= 400) {
                    cfg.routes.error(status.getCode(), ctx -> {
                        if (!JsonBody.sent(ctx)) {
                            // DEMO's 405 has no Allow header (fixture error-certificate-method-not-allowed).
                            ctx.res().setHeader("Allow", null);
                            Answers.json(ApiError.of(refusal(status, ctx))).send(ctx);
                        }
                    });
                }
            }

            cfg.routes.get("/health", Application::health);
            cfg.routes.head("/health", Application::health);

            cfg.routes.get(MockMetrics.PATH, ctx -> metrics(ctx, metrics));

            VersionRoutes.register(cfg.routes);
            CertificateRoutes.register(cfg.routes, sessions);
            SignatureRoutes.register(cfg.routes, sessions);
            AuthenticationRoutes.register(cfg.routes, sessions);
            SessionStatusRoutes.register(cfg.routes, sessions);
            AdminRoutes.register(cfg.routes, accounts);
        });
    }

    /** DEMO's message for a 405 (fixture error-certificate-method-not-allowed); for the rest the mock's own. */
    private static String refusal(HttpStatus status, Context ctx) {
        return switch (status) {
            case NOT_FOUND -> NOT_FOUND;
            case METHOD_NOT_ALLOWED -> "Method not allowed: " + ctx.method();
            default -> status.getMessage();
        };
    }

    /** The matched route template, or the concrete path of a request that matched none. */
    private static String route(Context ctx) {
        String route = matchedRoute(ctx);
        return route == null ? ctx.path() : route;
    }

    /** The matched route template, or {@code null} for a request that matched none: {@code ctx.endpoint()} throws for it. */
    private static String matchedRoute(Context ctx) {
        try {
            return ctx.endpoint().path;
        } catch (RuntimeException e) {
            return null;
        }
    }

    @OpenApi(summary = "The mock's metrics in the Prometheus text format", path = "/metrics", methods = HttpMethod.GET, tags = "Metrics",
            responses = @OpenApiResponse(status = "200", content = @OpenApiContent(from = String.class, mimeType = "text/plain")))
    private static void metrics(Context ctx, MockMetrics metrics) {
        ctx.contentType(MockMetrics.CONTENT_TYPE);
        ctx.result(metrics.scrape());
    }

    @OpenApi(summary = "Liveness probe", path = "/health", methods = HttpMethod.GET, tags = "Health",
            responses = @OpenApiResponse(status = "200", content = @OpenApiContent(from = Health.class)))
    private static void health(Context ctx) {
        JsonBody.object().string("status", "ok").send(ctx);
    }

    public record Health(String status) {
    }
}
