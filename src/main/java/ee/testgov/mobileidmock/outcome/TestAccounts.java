package ee.testgov.mobileidmock.outcome;

import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * Registry of the mock's accounts and the outcome each drives. An account is the pair of phone number
 * and national identity number. The built-in ones are the mock's own; none of them is a test number of
 * SK's DEMO service. More can be added while the mock runs ({@link #put}); they are in the memory of
 * the process, without a bound on their number. A built-in account can be given another result
 * ({@link #put}) and is set back to what it was built as by {@link #remove} and {@link #reset}; it
 * keeps its name and is never removed.
 *
 * <p>The table of the built-in accounts is a rule: account {@code NN} (01 to 11) exists once per country.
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

    /**
     * @param label   the account's number and country, as in {@code 07 EE}, or {@code A7 EE} for an added
     *                one: what a log says in place of the pair
     * @param builtIn whether the account is one of the mock's own
     */
    public record Account(String label, String phoneNumber, String nationalIdentityNumber, EndResult endResult,
                          String givenName, String surname, boolean builtIn) {
    }

    /**
     * What a {@link #remove} answered with.
     *
     * @param account the added account that was removed, or the built-in account as it is after this
     * @param changed whether anything changed: false for a built-in account that was as built already
     */
    public record Removal(Account account, boolean changed) {
    }

    /**
     * What a {@link #reset} did.
     *
     * @param left the accounts that were left when it was done
     */
    public record Reset(int removed, int setBack, List<Account> left) {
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

    /** The built-in accounts as they were built: written by the constructor and never again. */
    private final Map<String, Account> accounts = new LinkedHashMap<>();
    /** The built-in accounts that were given another result. Under the lock of {@link #added} only. */
    private final Map<String, Account> changed = new HashMap<>();
    /** The added accounts in the order of adding. Read and written under its own lock only. */
    private final Map<String, Account> added = new LinkedHashMap<>();
    /** The number in the label of the account added last: it counts up for the life of the process. */
    private int lastAdded;

    public TestAccounts() {
        for (int number = 1; number <= RESULTS.length; number++) {
            add("EE", ESTONIA, "30001010", number);
            add("LT", LITHUANIA, "30001015", number);
        }
    }

    /** All built-in accounts as they were built: 01 of Estonia, 01 of Lithuania, 02 of Estonia, and so on. */
    public Collection<Account> all() {
        return accounts.values();
    }

    /** The built-in account that has the pair, as it was built. */
    public Optional<Account> builtIn(String phoneNumber, String nationalIdentityNumber) {
        return Optional.ofNullable(accounts.get(key(phoneNumber, nationalIdentityNumber)));
    }

    /** The built-in accounts as they are now and then the added ones, in the order of adding. */
    public List<Account> listed() {
        synchronized (added) {
            return listedLocked();
        }
    }

    private List<Account> listedLocked() {
        List<Account> listed = new ArrayList<>();
        accounts.forEach((key, builtIn) -> listed.add(changed.getOrDefault(key, builtIn)));
        listed.addAll(added.values());
        return listed;
    }

    public Optional<Account> find(String phoneNumber, String nationalIdentityNumber) {
        String key = key(phoneNumber, nationalIdentityNumber);
        Account builtIn = accounts.get(key);
        synchronized (added) {
            return Optional.ofNullable(builtIn != null ? changed.getOrDefault(key, builtIn) : added.get(key));
        }
    }

    /**
     * Adds an account, or replaces the account that has the pair: that one keeps its label. A built-in
     * one stays built in and keeps the name it was built with, whatever name is given here: its
     * certificate is the PKI's for as long as the PKI has it, and no reset of the mock would take a
     * name back out of it.
     */
    public Account put(String phoneNumber, String nationalIdentityNumber, EndResult endResult, String givenName, String surname) {
        String key = key(phoneNumber, nationalIdentityNumber);
        Account builtIn = accounts.get(key);
        synchronized (added) {
            if (builtIn != null) {
                if (builtIn.endResult() == endResult) {
                    changed.remove(key);
                    return builtIn;
                }
                Account account = new Account(builtIn.label(), phoneNumber, nationalIdentityNumber, endResult,
                        builtIn.givenName(), builtIn.surname(), true);
                changed.put(key, account);
                return account;
            }
            Account before = added.get(key);
            String label = before != null ? before.label() : "A" + ++lastAdded + " " + OutcomeEngine.country(phoneNumber);
            Account account = new Account(label, phoneNumber, nationalIdentityNumber, endResult, givenName, surname, false);
            added.put(key, account);
            return account;
        }
    }

    /**
     * Removes an added account, or sets a built-in one back to what it was built as.
     *
     * @return none if no account has the pair
     */
    public Optional<Removal> remove(String phoneNumber, String nationalIdentityNumber) {
        String key = key(phoneNumber, nationalIdentityNumber);
        Account builtIn = accounts.get(key);
        synchronized (added) {
            if (builtIn != null) {
                return Optional.of(new Removal(builtIn, changed.remove(key) != null));
            }
            return Optional.ofNullable(added.remove(key)).map(account -> new Removal(account, true));
        }
    }

    /** Removes every added account and sets every built-in one back to what it was built as. */
    public Reset reset() {
        synchronized (added) {
            int removed = added.size();
            int setBack = changed.size();
            added.clear();
            changed.clear();
            return new Reset(removed, setBack, listedLocked());
        }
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
                new Account(suffix + " " + country, phoneNumber, nationalIdentityNumber, RESULTS[number - 1], GIVEN_NAME, SURNAME, true));
    }

    private static String key(String phoneNumber, String nationalIdentityNumber) {
        return phoneNumber + "/" + nationalIdentityNumber;
    }
}
