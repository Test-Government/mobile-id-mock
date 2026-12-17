package ee.testgov.mobileidmock;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;
import ee.testgov.mobileidmock.config.MockConfig;
import ee.testgov.mobileidmock.http.AdminRoutes;
import ee.testgov.mobileidmock.http.BadRequestException;
import ee.testgov.mobileidmock.http.RequestJson;
import ee.testgov.mobileidmock.outcome.TestAccounts;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.io.IOException;
import java.io.Serial;
import java.nio.file.FileSystemException;
import java.nio.file.Files;
import java.nio.file.InvalidPathException;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * The accounts the mock starts with, read once from the file {@code ACCOUNTS_FILE} names
 * (docs/adr/0013). The file has the shape {@code GET /admin/accounts} answers, so the list of a
 * running mock is such a file: {@code {"accounts":[{nationalIdentityNumber, phoneNumber, endResult,
 * givenName, surname, ca}]}}, the names and the CA optional and any other member ignored, and nothing after the
 * object. An entry is held to what a {@code PUT} of the account is held to ({@link AdminRoutes#checked}).
 *
 * <p>A file that cannot be used is refused whole, and the mock does not start. The reason names an
 * entry by its position and never by a number or a name of it: it goes to the log.
 */
public final class AccountsFile {

    private static final Logger log = LoggerFactory.getLogger(AccountsFile.class);

    private AccountsFile() {
    }

    /** Why a file was refused, in words that are fit for the log. */
    public static final class RefusedException extends RuntimeException {

        @Serial
        private static final long serialVersionUID = 1L;

        RefusedException(String file, String reason) {
            super(MockConfig.ACCOUNTS_FILE + " " + file + ": " + reason);
        }
    }

    @JsonIgnoreProperties(ignoreUnknown = true)
    record Content(List<Entry> accounts) {
    }

    @JsonIgnoreProperties(ignoreUnknown = true)
    record Entry(String nationalIdentityNumber, String phoneNumber, String endResult, String givenName, String surname,
                 String ca) {
    }

    /**
     * The registry of the built-in accounts and those of the file, set in the order of the file.
     *
     * @param path what {@code ACCOUNTS_FILE} holds; white space around it is not part of the path
     * @throws RefusedException if that is no path, the file cannot be read, is not JSON of the shape
     *                          above, or has an entry a {@code PUT} would refuse or one that names the
     *                          pair of an earlier entry
     */
    public static TestAccounts read(String path) {
        String file = path.strip();
        byte[] bytes;
        try {
            Path named = Path.of(file);
            if (Files.isDirectory(named)) {
                throw new RefusedException(file, "the path is a directory, not a file");
            }
            bytes = Files.readAllBytes(named);
        } catch (InvalidPathException e) {
            throw new RefusedException(file, "this is not a path (" + e.getReason() + ")");
        } catch (IOException e) {
            // The exception's own message is the path, which the reason has already. What the file
            // system says besides is its own words for why.
            String why = e instanceof FileSystemException refused && refused.getReason() != null ? ": " + refused.getReason() : "";
            throw new RefusedException(file, "the file cannot be read (" + e.getClass().getSimpleName() + why + ")");
        }
        Content content;
        try {
            // What the parser says of a text it cannot read quotes the text: it is not passed on.
            content = new RequestJson().fromJsonDocument(bytes, Content.class);
        } catch (BadRequestException e) {
            throw new RefusedException(file, "the file is not JSON of the form {\"accounts\":[{...}]} with strings for members");
        }
        if (content.accounts() == null) {
            throw new RefusedException(file, "the file has no accounts member");
        }

        TestAccounts builtIn = new TestAccounts();
        List<TestAccounts.Start> start = new ArrayList<>();
        Map<String, Integer> positions = new HashMap<>();
        for (int position = 1; position <= content.accounts().size(); position++) {
            Entry entry = content.accounts().get(position - 1);
            try {
                start.add(checked(builtIn, entry));
            } catch (BadRequestException e) {
                throw new RefusedException(file, "entry " + position + ": " + e.getMessage());
            }
            Integer earlier = positions.putIfAbsent(entry.phoneNumber() + "/" + entry.nationalIdentityNumber(), position);
            if (earlier != null) {
                throw new RefusedException(file, "entry " + position + " names the pair of entry " + earlier);
            }
        }

        TestAccounts accounts = new TestAccounts(start);
        log.info("{} account(s) read from {} {}", start.size(), MockConfig.ACCOUNTS_FILE, file);
        for (TestAccounts.Start account : start) {
            accounts.find(account.phoneNumber(), account.nationalIdentityNumber())
                    .ifPresent(set -> log.info("account {} is set and ends as {}", set.label(), set.endResult()));
        }
        return accounts;
    }

    private static TestAccounts.Start checked(TestAccounts builtIn, Entry entry) {
        if (entry == null) {
            throw new BadRequestException("an account must be an object");
        }
        if (entry.nationalIdentityNumber() == null) {
            throw new BadRequestException("nationalIdentityNumber must not be null");
        }
        if (entry.phoneNumber() == null) {
            throw new BadRequestException("phoneNumber must not be null");
        }
        return AdminRoutes.checked(builtIn, entry.phoneNumber(), entry.nationalIdentityNumber(),
                entry.endResult(), entry.givenName(), entry.surname(), entry.ca());
    }
}
