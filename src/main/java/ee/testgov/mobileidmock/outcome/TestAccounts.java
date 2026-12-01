package ee.testgov.mobileidmock.outcome;

import java.util.Collection;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Optional;

/**
 * Registry of the mock's own test accounts and the outcome each drives. An account is the pair of phone
 * number and national identity number; none of them is a test number of SK's DEMO service.
 *
 * <p>The table is a rule: account {@code NN} (01 to 11) exists once per country.
 * <ul>
 *   <li>Estonia: phone {@code +372009000NN}, identity number {@code 30001010NN} plus its check digit.</li>
 *   <li>Lithuania: phone {@code +370009000NN}, identity number {@code 30001015NN} plus its check digit.</li>
 * </ul>
 * The phone numbers have a national number that starts with 0, which neither country's published
 * numbering plan gives to a subscriber. The identity numbers are valid in format (a man born on 1 January 1900) and carry a
 * correct check digit, which {@link #checkDigit} computes the same way for both countries.
 */
public final class TestAccounts {

    /** Subject name the certificates of every built-in account are issued under. */
    public static final String GIVEN_NAME = "TESTER ÕIE";
    public static final String SURNAME = "MOCK-ŽŠ TESTING";

    /** @param label the account's number and country, as in {@code 07 EE}: what a log says in place of the pair */
    public record Account(String label, String phoneNumber, String nationalIdentityNumber, EndResult endResult,
                          String givenName, String surname) {
    }

    private static final String ESTONIA = "+372";
    private static final String LITHUANIA = "+370";

    /** Outcome of account {@code NN}, by position: 01 to 04 are {@code OK}, 05 to 11 one failure each. */
    private static final EndResult[] RESULTS = {
            EndResult.OK, EndResult.OK, EndResult.OK, EndResult.OK,
            EndResult.NOT_MID_CLIENT,
            EndResult.DELIVERY_ERROR,
            EndResult.USER_CANCELLED,
            EndResult.SIGNATURE_HASH_MISMATCH,
            EndResult.SIM_ERROR,
            EndResult.PHONE_ABSENT,
            EndResult.TIMEOUT
    };

    private final Map<String, Account> accounts = new LinkedHashMap<>();

    public TestAccounts() {
        for (int number = 1; number <= RESULTS.length; number++) {
            add("EE", ESTONIA, "30001010", number);
            add("LT", LITHUANIA, "30001015", number);
        }
    }

    /** All built-in accounts: 01 of Estonia, 01 of Lithuania, 02 of Estonia, and so on. */
    public Collection<Account> all() {
        return accounts.values();
    }

    public Optional<Account> find(String phoneNumber, String nationalIdentityNumber) {
        return Optional.ofNullable(accounts.get(key(phoneNumber, nationalIdentityNumber)));
    }

    /**
     * The check digit of an Estonian or Lithuanian personal code, from its first ten digits: the weighted
     * sum modulo 11 with the weights 1 to 9 and 1, with the weights 3 to 9 and 1 to 3 if that gives 10,
     * and 0 if that gives 10 again.
     */
    public static int checkDigit(String firstTenDigits) {
        int remainder = weightedSum(firstTenDigits, 1) % 11;
        if (remainder == 10) {
            remainder = weightedSum(firstTenDigits, 3) % 11;
        }
        return remainder == 10 ? 0 : remainder;
    }

    private static int weightedSum(String digits, int firstWeight) {
        int sum = 0;
        for (int i = 0; i < 10; i++) {
            sum += (digits.charAt(i) - '0') * ((firstWeight - 1 + i) % 9 + 1);
        }
        return sum;
    }

    private void add(String country, String callingCode, String identityPrefix, int number) {
        String suffix = String.format("%02d", number);
        String phoneNumber = callingCode + "009000" + suffix;
        String firstTenDigits = identityPrefix + suffix;
        String nationalIdentityNumber = firstTenDigits + checkDigit(firstTenDigits);
        accounts.put(key(phoneNumber, nationalIdentityNumber),
                new Account(suffix + " " + country, phoneNumber, nationalIdentityNumber, RESULTS[number - 1], GIVEN_NAME, SURNAME));
    }

    private static String key(String phoneNumber, String nationalIdentityNumber) {
        return phoneNumber + "/" + nationalIdentityNumber;
    }
}
