package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.config.MockConfig;
import ee.testgov.mobileidmock.dto.AccountRequest;
import ee.testgov.mobileidmock.outcome.EndResult;
import ee.testgov.mobileidmock.outcome.TestAccounts;
import ee.testgov.mobileidmock.outcome.TestAccounts.Account;
import io.javalin.config.RoutesConfig;
import io.javalin.http.Context;
import io.javalin.openapi.HttpMethod;
import io.javalin.openapi.OpenApi;
import io.javalin.openapi.OpenApiContent;
import io.javalin.openapi.OpenApiParam;
import io.javalin.openapi.OpenApiRequestBody;
import io.javalin.openapi.OpenApiResponse;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.util.Arrays;
import java.util.List;
import java.util.Optional;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/**
 * The mock's own routes for its accounts, outside the Mobile-ID API: list them, add one, replace one,
 * remove an added one (docs/adr/0012). An account is named by its pair in the path, the identity number
 * first. A built-in account can be replaced and is never removed: DELETE sets it back to what it was
 * built as. A reset goes back to the accounts the mock started with: the built-in ones as they were
 * built, and those of the accounts file if there is one (docs/adr/0013). Nobody is asked for a
 * credential, as everywhere in the mock. An added account can name the CA of the PKI that issues its
 * certificates (docs/adr/0014).
 *
 * <p>The log names an added account by its label, like a built-in one. The pair of a request that
 * matched one of these routes is in no log line: the access log has the route.
 */
public final class AdminRoutes {

    private static final Logger log = LoggerFactory.getLogger(AdminRoutes.class);

    private static final String ACCOUNTS = "/admin/accounts";
    private static final String ACCOUNT = ACCOUNTS + "/{nationalIdentityNumber}/{phoneNumber}";

    /** The mock's own wording, all of it. */
    static final String NO_ACCOUNT = "Account does not exist";
    static final String BUILT_IN_NAME = "The name of a built-in account cannot be changed";
    static final String CONTROL_CHARACTERS = " must not contain control characters";
    static final String BUILT_IN_CA = "The CA of a built-in account cannot be changed";
    static final String CA_FORM = "ca must be the name of a CA: letters, digits, '.', '_' and '-'";
    /** What the chart holds {@code pki.ca} to: the name goes into the path of a request to the PKI. */
    private static final Pattern CA_NAME = Pattern.compile("[A-Za-z0-9._-]+");
    static final String END_RESULTS = "endResult allowed values are: "
            + Arrays.stream(EndResult.values()).map(EndResult::name).collect(Collectors.joining(", "));

    private AdminRoutes() {
    }

    public static void register(RoutesConfig routes, TestAccounts accounts) {
        routes.get(ACCOUNTS, ctx -> list(ctx, accounts));
        routes.get(ACCOUNT, ctx -> get(ctx, accounts));
        // HEAD is GET without the body, as for every other path that has GET.
        routes.head(ACCOUNTS, ctx -> list(ctx, accounts));
        routes.head(ACCOUNT, ctx -> get(ctx, accounts));
        routes.put(ACCOUNT, ctx -> put(ctx, accounts));
        routes.delete(ACCOUNT, ctx -> delete(ctx, accounts));
        routes.post(ACCOUNTS + "/reset", ctx -> reset(ctx, accounts));
    }

    @OpenApi(summary = "List every account: the built-in ones as they are now, then the added ones", tags = "Admin",
            path = "/admin/accounts", methods = HttpMethod.GET,
            responses = @OpenApiResponse(status = "200", content = @OpenApiContent(from = Accounts.class)))
    private static void list(Context ctx, TestAccounts accounts) {
        Answers.json(accounts.listed()).send(ctx);
    }

    @OpenApi(summary = "Get one account, built-in or added", tags = "Admin",
            path = "/admin/accounts/{nationalIdentityNumber}/{phoneNumber}", methods = HttpMethod.GET,
            pathParams = {
                    @OpenApiParam(name = "nationalIdentityNumber", required = true, description = "11 digits"),
                    @OpenApiParam(name = "phoneNumber", required = true, description = "+ and 8 to 30 digits; the + as it is or as %2B")
            },
            responses = {
                    @OpenApiResponse(status = "200", content = @OpenApiContent(from = Account.class)),
                    @OpenApiResponse(status = "400", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "404", content = @OpenApiContent(from = ApiError.class))
            })
    private static void get(Context ctx, TestAccounts accounts) {
        Pair pair = Pair.of(ctx);
        answer(ctx, accounts.find(pair.phoneNumber(), pair.nationalIdentityNumber()));
    }

    @OpenApi(summary = "Add an account, or replace the account that has the pair", tags = "Admin",
            description = "The names are optional and default to those the built-in accounts were built with. "
                    + "ca is optional: the PKI's name of the CA that issues the account's certificates, in place of the one "
                    + "the mock is configured with (PKI_CA). An account without one is answered without the member. "
                    + "A built-in account can be given another endResult: it keeps its label, its name and its CA and stays built in.",
            path = "/admin/accounts/{nationalIdentityNumber}/{phoneNumber}", methods = HttpMethod.PUT,
            pathParams = {
                    @OpenApiParam(name = "nationalIdentityNumber", required = true, description = "11 digits"),
                    @OpenApiParam(name = "phoneNumber", required = true, description = "+ and 8 to 30 digits; the + as it is or as %2B")
            },
            requestBody = @OpenApiRequestBody(required = true, content = @OpenApiContent(from = AccountRequest.class)),
            responses = {
                    @OpenApiResponse(status = "200", content = @OpenApiContent(from = Account.class)),
                    @OpenApiResponse(status = "400", content = @OpenApiContent(from = ApiError.class))
            })
    private static void put(Context ctx, TestAccounts accounts) {
        Pair pair = Pair.of(ctx);
        AccountRequest request = ctx.bodyAsClass(AccountRequest.class);
        TestAccounts.Start checked = checked(accounts, pair.phoneNumber(), pair.nationalIdentityNumber(),
                request.endResult(), request.givenName(), request.surname(), request.ca());
        Account account = accounts.put(checked.phoneNumber(), checked.nationalIdentityNumber(), checked.endResult(),
                checked.givenName(), checked.surname(), checked.ca());
        log.info("account {} is set and ends as {}", account.label(), account.endResult());
        Answers.json(account).send(ctx);
    }

    /**
     * What an account is held to before it is set, by a {@code PUT} and by an entry of the accounts
     * file alike: the form of the pair, an end result the mock has, names as {@link #name} keeps
     * them, a CA name of the form the PKI's have, and for the pair of a built-in account the name it
     * was built with and no CA.
     *
     * @return the account as it is to be set
     * @throws BadRequestException with the reason, which holds nothing of the pair or the names
     */
    public static TestAccounts.Start checked(TestAccounts accounts, String phoneNumber, String nationalIdentityNumber,
                                             String endResultName, String givenNameGiven, String surnameGiven, String caGiven) {
        RequestValidation.pair(phoneNumber, nationalIdentityNumber);
        EndResult endResult = endResult(endResultName);
        String givenName = name("givenName", givenNameGiven, TestAccounts.GIVEN_NAME);
        String surname = name("surname", surnameGiven, TestAccounts.SURNAME);
        String ca = ca(caGiven);
        accounts.builtIn(phoneNumber, nationalIdentityNumber).ifPresent(builtIn -> {
            if (!builtIn.givenName().equals(givenName) || !builtIn.surname().equals(surname)) {
                throw new BadRequestException(BUILT_IN_NAME);
            }
            if (ca != null) {
                throw new BadRequestException(BUILT_IN_CA);
            }
        });
        return new TestAccounts.Start(phoneNumber, nationalIdentityNumber, endResult, givenName, surname, ca);
    }

    /**
     * The name of a CA as the account keeps it: without the white space around it, and none when it
     * is absent or blank. Whether the PKI has a CA of that name is not asked: an account that is
     * given one the PKI lacks is answered 500 where it needs a certificate.
     */
    private static String ca(String ca) {
        if (ca == null || ca.isBlank()) {
            return null;
        }
        String stripped = ca.strip();
        // "." and ".." have the form and are no name: in a path they are the directory and its parent.
        if (!CA_NAME.matcher(stripped).matches() || stripped.equals(".") || stripped.equals("..")) {
            throw new BadRequestException(CA_FORM);
        }
        return stripped;
    }

    @OpenApi(summary = "Remove an added account, or set a built-in one back to what it was built as", tags = "Admin",
            description = "Answers the added account that was removed, or the built-in account as it is after this.",
            path = "/admin/accounts/{nationalIdentityNumber}/{phoneNumber}", methods = HttpMethod.DELETE,
            pathParams = {
                    @OpenApiParam(name = "nationalIdentityNumber", required = true, description = "11 digits"),
                    @OpenApiParam(name = "phoneNumber", required = true, description = "+ and 8 to 30 digits; the + as it is or as %2B")
            },
            responses = {
                    @OpenApiResponse(status = "200", content = @OpenApiContent(from = Account.class)),
                    @OpenApiResponse(status = "400", content = @OpenApiContent(from = ApiError.class)),
                    @OpenApiResponse(status = "404", content = @OpenApiContent(from = ApiError.class))
            })
    private static void delete(Context ctx, TestAccounts accounts) {
        Pair pair = Pair.of(ctx);
        Optional<TestAccounts.Removal> removed = accounts.remove(pair.phoneNumber(), pair.nationalIdentityNumber());
        removed.filter(TestAccounts.Removal::changed).map(TestAccounts.Removal::account).ifPresent(account -> {
            if (account.builtIn()) {
                log.info("account {} is set back and ends as {}", account.label(), account.endResult());
            } else {
                log.info("account {} is removed", account.label());
            }
        });
        answer(ctx, removed.map(TestAccounts.Removal::account));
    }

    @OpenApi(summary = "Go back to the accounts the mock started with", tags = "Admin",
            description = "Removes every added account, sets every built-in one back to what it was built as and then sets "
                    + "the accounts of ACCOUNTS_FILE again, if the mock was started with one. Answers the list that is left.",
            path = "/admin/accounts/reset", methods = HttpMethod.POST,
            responses = @OpenApiResponse(status = "200", content = @OpenApiContent(from = Accounts.class)))
    private static void reset(Context ctx, TestAccounts accounts) {
        TestAccounts.Reset reset = accounts.reset();
        if (reset.started() == 0) {
            log.info("{} added account(s) removed, {} built-in account(s) set back", reset.removed(), reset.setBack());
        } else {
            log.info("{} added account(s) removed, {} built-in account(s) set back, {} account(s) of {} set again",
                    reset.removed(), reset.setBack(), reset.started(), MockConfig.ACCOUNTS_FILE);
        }
        Answers.json(reset.left()).send(ctx);
    }

    private static void answer(Context ctx, Optional<Account> account) {
        if (account.isEmpty()) {
            Answers.json(ApiError.of(NO_ACCOUNT)).send(ctx.status(404));
            return;
        }
        Answers.json(account.get()).send(ctx);
    }

    private static EndResult endResult(String name) {
        if (name == null) {
            throw new BadRequestException("endResult must not be null");
        }
        for (EndResult endResult : EndResult.values()) {
            if (endResult.name().equals(name)) {
                return endResult;
            }
        }
        throw new BadRequestException(END_RESULTS);
    }

    /**
     * A name as the account keeps it: without the white space around it, and the built-in accounts'
     * when it is absent or blank. A control character is refused: no certificate subject holds one.
     * What else the PKI takes for a name has not been tried, so nothing else is refused here.
     */
    private static String name(String member, String name, String builtIn) {
        if (name == null || name.isBlank()) {
            return builtIn;
        }
        String stripped = name.strip();
        if (stripped.chars().anyMatch(Character::isISOControl)) {
            throw new BadRequestException(member + CONTROL_CHARACTERS);
        }
        return stripped;
    }

    /** The pair of the path, in the form the API accepts: anything else is a 400 with the API's message. */
    private record Pair(String phoneNumber, String nationalIdentityNumber) {

        static Pair of(Context ctx) {
            Pair pair = new Pair(ctx.pathParam("phoneNumber"), ctx.pathParam("nationalIdentityNumber"));
            RequestValidation.pair(pair.phoneNumber(), pair.nationalIdentityNumber());
            return pair;
        }
    }

    /** The list as the OpenAPI document describes it. */
    public record Accounts(List<Account> accounts) {
    }
}
