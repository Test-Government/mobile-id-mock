package ee.testgov.mobileidmock.outcome;

import java.util.Optional;

/**
 * Resolves the outcome of a request from its phone number and national identity number: an
 * account, built-in or added, gives its result, anything else is not a Mobile-ID user.
 */
public final class OutcomeEngine {

    private final TestAccounts accounts;

    public OutcomeEngine(TestAccounts accounts) {
        this.accounts = accounts;
    }

    public Optional<Resolution> resolve(String phoneNumber, String nationalIdentityNumber) {
        return accounts.find(phoneNumber, nationalIdentityNumber)
                .map(account -> new Resolution(account.label(), account.phoneNumber(), account.nationalIdentityNumber(),
                        country(account.phoneNumber()), account.endResult(), account.givenName(), account.surname(), account.ca()));
    }

    /** The country a certificate is issued for, from the calling code: Lithuanian numbers start with +370. */
    static String country(String phoneNumber) {
        return phoneNumber.startsWith("+370") ? "LT" : "EE";
    }

    /** The resolved user, its end result, and the subject name to issue its certificates under. */
    public record Resolution(String account, String phoneNumber, String nationalIdentityNumber, String country,
                             EndResult endResult, String givenName, String surname, String ca) {
    }
}
