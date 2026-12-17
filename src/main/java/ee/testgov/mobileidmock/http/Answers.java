package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.dto.CertificateResponse;
import ee.testgov.mobileidmock.dto.SessionResponse;
import ee.testgov.mobileidmock.outcome.TestAccounts;
import ee.testgov.mobileidmock.session.SessionStatusView;

import java.util.List;

/**
 * The wire form of every JSON answer of the API, one method each: which members there are, in which
 * order, and when a member is absent. No member is ever {@code null}. The order is the one of the DEMO
 * service's answers in the fixtures; the answers under {@code /admin} are the mock's own.
 */
public final class Answers {

    private Answers() {
    }

    /** Every non-200 answer: {@code error}, {@code time}, {@code traceId}, all three always. */
    public static JsonBody json(ApiError error) {
        return JsonBody.object().string("error", error.error()).string("time", error.time()).string("traceId", error.traceId());
    }

    /** {@code POST /certificate}: {@code result}, {@code cert} for {@code OK} only, {@code time}, {@code traceId}. */
    public static JsonBody json(CertificateResponse response) {
        JsonBody json = JsonBody.object().string("result", response.result());
        if (response.cert() != null) {
            json.string("cert", response.cert());
        }
        return json.string("time", response.time()).string("traceId", response.traceId());
    }

    /**
     * An account under {@code /admin/accounts}: {@code label}, {@code nationalIdentityNumber},
     * {@code phoneNumber}, {@code endResult}, {@code givenName}, {@code surname}, {@code builtIn}, all
     * seven always, and before {@code builtIn} the member {@code ca} for an account that names its CA.
     */
    public static JsonBody json(TestAccounts.Account account) {
        JsonBody json = JsonBody.object()
                .string("label", account.label())
                .string("nationalIdentityNumber", account.nationalIdentityNumber())
                .string("phoneNumber", account.phoneNumber())
                .string("endResult", account.endResult().name())
                .string("givenName", account.givenName())
                .string("surname", account.surname());
        if (account.ca() != null) {
            json = json.string("ca", account.ca());
        }
        return json.bool("builtIn", account.builtIn());
    }

    /** The list of accounts: {@code accounts}, an array of them in the order given. */
    public static JsonBody json(List<TestAccounts.Account> accounts) {
        return JsonBody.object().array("accounts", accounts.stream().map(Answers::json).toList());
    }

    /** A session init: {@code sessionID} and nothing else. */
    public static JsonBody json(SessionResponse response) {
        return JsonBody.object().string("sessionID", response.sessionID());
    }

    /**
     * A session status: {@code state}, {@code result}, {@code signature} with {@code algorithm} and
     * {@code value}, {@code cert}, {@code time}, {@code traceId}. {@code state}, {@code time} and
     * {@code traceId} are always there; {@code result} once the session is complete, {@code signature}
     * for {@code OK}, {@code cert} for an {@code OK} authentication.
     */
    public static JsonBody json(SessionStatusView status) {
        JsonBody json = JsonBody.object().string("state", status.state());
        if (status.result() != null) {
            json.string("result", status.result());
        }
        if (status.signature() != null) {
            json.object("signature", JsonBody.object()
                    .string("algorithm", status.signature().algorithm())
                    .string("value", status.signature().value()));
        }
        if (status.cert() != null) {
            json.string("cert", status.cert());
        }
        return json.string("time", status.time()).string("traceId", status.traceId());
    }
}
