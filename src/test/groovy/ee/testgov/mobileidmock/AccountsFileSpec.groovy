package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.demo.Template
import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.TestCertificateProvider
import io.restassured.http.ContentType
import spock.lang.TempDir

import java.nio.file.Files
import java.nio.file.Path

/**
 * The accounts a mock starts with, from the file {@code ACCOUNTS_FILE} names (docs/adr/0013): what the
 * file may hold, what the admin routes do with its accounts, and the files the mock does not start
 * with. The pairs are made by the rule of the mock's own accounts with a number above 11, as in
 * {@link AdminAccountsSpec}.
 */
class AccountsFileSpec extends MockSpec {

    static final String PHONE = AdminAccountsSpec.PHONE
    static final String CODE = AdminAccountsSpec.CODE
    static final String LT_PHONE = AdminAccountsSpec.LT_PHONE
    static final String LT_CODE = AdminAccountsSpec.LT_CODE
    static final String OTHER_PHONE = "+37200900014"
    static final String OTHER_CODE = AdminAccountsSpec.code("3000101014")

    @TempDir
    Path directory

    String file(Object content) {
        Path file = directory.resolve("accounts.json")
        Files.writeString(file, content instanceof String ? content : Template.JSON.writeValueAsString(content))
        file.toString()
    }

    static Map entry(String code, String phone, String endResult, Map more = [:]) {
        [nationalIdentityNumber: code, phoneNumber: phone, endResult: endResult] + more
    }

    List<Map> listed() { http().get("/admin/accounts").jsonPath().getList("accounts") }

    String refusal(Object content) {
        try {
            startMock(accountsFile: file(content))
        } catch (AccountsFile.RefusedException e) {
            return e.message
        }
        null
    }

    def "the accounts of the file are added accounts with the labels A1, A2 in the order of the file, listed after the built-in ones"() {
        given:
        startMock(certs: new TestCertificateProvider(), accountsFile: file([accounts: [
                entry(LT_CODE, LT_PHONE, "TIMEOUT"),
                entry(CODE, PHONE, "OK", [givenName: " MARI-LIIS ", surname: "O'TESTER", ca: " " + AdminAccountsSpec.OTHER_CA])]]))

        expect:
        listed().size() == 24
        listed()[22] == [label: "A1 LT", nationalIdentityNumber: LT_CODE, phoneNumber: LT_PHONE, endResult: "TIMEOUT",
                         givenName: TestAccounts.GIVEN_NAME, surname: TestAccounts.SURNAME, builtIn: false]
        listed()[23] == [label: "A2 EE", nationalIdentityNumber: CODE, phoneNumber: PHONE, endResult: "OK",
                         givenName: "MARI-LIIS", surname: "O'TESTER", ca: AdminAccountsSpec.OTHER_CA, builtIn: false]

        and: "they are accounts of the API"
        def id = postJson("${BASE}/signature", sessionRequest(PHONE, CODE)).jsonPath().getString("sessionID")
        http().get("${BASE}/signature/session/${id}").jsonPath().getString("result") == "OK"
        postJson("${BASE}/certificate", sessionRequest(LT_PHONE, LT_CODE)).jsonPath().getString("result") == "OK"

        and: "an account added over the API goes on counting"
        http().contentType(ContentType.JSON).body([endResult: "OK"]).put(AdminAccountsSpec.path(OTHER_CODE, OTHER_PHONE))
                .jsonPath().getString("label") == "A3 EE"
    }

    def "without a file, and with one that has no account, the mock starts with the built-in accounts"() {
        given:
        startMock(accountsFile: accountsFile.call(this))

        expect:
        listed().size() == 22

        where:
        accountsFile << [{ "" }, { "  " }, { it.file([accounts: []]) }]
    }

    def "a file with a byte order mark in front, and a path with white space around it, are read all the same"() {
        given:
        String path = file("\uFEFF" + Template.JSON.writeValueAsString([accounts: [entry(CODE, PHONE, "OK")]]) + "\n")
        startMock(accountsFile: "  ${path} ")

        expect:
        Files.readAllBytes(Path.of(path))[0..2] == [0xEF, 0xBB, 0xBF].collect { it as byte }
        listed()*.label.drop(22) == ["A1 EE"]
    }

    def "the list a running mock answers is a file another one starts with, and has the same list"() {
        given: "a mock with an added account and a built-in one that was given another result"
        startMock()
        http().contentType(ContentType.JSON).body([endResult: "SIM_ERROR", givenName: "MARI"]).put(AdminAccountsSpec.path(CODE, PHONE))
        http().contentType(ContentType.JSON).body([endResult: "OK", ca: AdminAccountsSpec.OTHER_CA]).put(AdminAccountsSpec.path(LT_CODE, LT_PHONE))
        http().contentType(ContentType.JSON).body([endResult: "TIMEOUT"]).put(AdminAccountsSpec.path(OK_CODE, OK_PHONE))
        byte[] saved = http().get("/admin/accounts").asByteArray()
        app.stop()

        when:
        startMock(accountsFile: file(new String(saved, "UTF-8")))

        then:
        http().get("/admin/accounts").asByteArray() == saved
        listed()*.ca.findAll() == [AdminAccountsSpec.OTHER_CA]
        listed().find { it.phoneNumber == OK_PHONE } == [label: "01 EE", nationalIdentityNumber: OK_CODE, phoneNumber: OK_PHONE,
                                                         endResult: "TIMEOUT", givenName: TestAccounts.GIVEN_NAME,
                                                         surname: TestAccounts.SURNAME, builtIn: true]
    }

    def "an account of the file is replaced and removed like any added one, and a reset goes back to the file"() {
        given: "a file with two accounts and another result for a built-in one"
        startMock(accountsFile: file([accounts: [entry(CODE, PHONE, "OK"), entry(LT_CODE, LT_PHONE, "TIMEOUT"),
                                                  entry(CANCEL_CODE, CANCEL_PHONE, "PHONE_ABSENT")]]))
        byte[] atStart = http().get("/admin/accounts").asByteArray()

        when: "one is replaced, one removed, one added, and the built-in one set back"
        def replaced = http().contentType(ContentType.JSON).body([endResult: "SIM_ERROR"]).put(AdminAccountsSpec.path(CODE, PHONE))
        def removed = http().delete(AdminAccountsSpec.path(LT_CODE, LT_PHONE))
        http().contentType(ContentType.JSON).body([endResult: "OK"]).put(AdminAccountsSpec.path(OTHER_CODE, OTHER_PHONE))
        def setBack = http().delete(AdminAccountsSpec.path(CANCEL_CODE, CANCEL_PHONE))

        then:
        replaced.jsonPath().getString("label") == "A1 EE"
        replaced.jsonPath().getString("endResult") == "SIM_ERROR"
        removed.jsonPath().getString("label") == "A2 LT"
        http().get(AdminAccountsSpec.path(LT_CODE, LT_PHONE)).statusCode() == 404
        setBack.jsonPath().getString("endResult") == "USER_CANCELLED"
        listed()*.label.drop(22) == ["A1 EE", "A3 EE"]

        when:
        def reset = http().post("/admin/accounts/reset")

        then: "the list is the one the mock started with, labels and all"
        reset.asByteArray() == atStart
        http().get("/admin/accounts").asByteArray() == atStart
        listed().find { it.phoneNumber == CANCEL_PHONE }.endResult == "PHONE_ABSENT"

        and: "a removed account of the file that is added again before the reset is a new one, and the reset has the old one"
        http().delete(AdminAccountsSpec.path(LT_CODE, LT_PHONE))
        http().contentType(ContentType.JSON).body([endResult: "OK"]).put(AdminAccountsSpec.path(LT_CODE, LT_PHONE))
                .jsonPath().getString("label") == "A4 LT"
        http().post("/admin/accounts/reset").asByteArray() == atStart
    }

    def "an entry for a built-in account with the result and the name it was built with changes nothing"() {
        given:
        startMock(accountsFile: file([accounts: [entry(OK_CODE, OK_PHONE, "OK", names)]]))

        expect:
        listed() == new TestAccounts().all().collect {
            [label   : it.label(), nationalIdentityNumber: it.nationalIdentityNumber(), phoneNumber: it.phoneNumber(),
             endResult: it.endResult().name(), givenName: it.givenName(), surname: it.surname(), builtIn: true]
        }

        where:
        names << [[:], [givenName: TestAccounts.GIVEN_NAME, surname: TestAccounts.SURNAME], [label: "99 XX", builtIn: false, other: [1, 2]]]
    }

    def "the mock does not start with a file it cannot use, and says which entry and why without a number of it: #why"() {
        when:
        String message = refusal(content)

        then:
        message != null
        message.startsWith("ACCOUNTS_FILE ${directory.resolve("accounts.json")}: ")
        message.endsWith(": " + why)
        [PHONE, CODE, LT_PHONE, LT_CODE, OK_PHONE, OK_CODE, "MARI"].every {
            !message.contains(it.replace("+", "")) && !message.contains(it.substring(0, Math.min(10, it.length())))
        }
        app == null

        where:
        content                                                                                      || why
        "not json " + CODE                                                                           || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        ""                                                                                           || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        "null"                                                                                       || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        [entry(CODE, PHONE, "OK")]                                                                   || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        [accounts: [[nationalIdentityNumber: CODE as Long, phoneNumber: PHONE, endResult: "OK"]]]    || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        [accounts: [PHONE]]                                                                          || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        Template.JSON.writeValueAsString([accounts: [entry(CODE, PHONE, "OK")]]) * 2                 || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        Template.JSON.writeValueAsString([accounts: [entry(CODE, PHONE, "OK")]]) + "\n]"             || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        [:]                                                                                          || "the file has no accounts member"
        [accounts: null]                                                                             || "the file has no accounts member"
        [accounts: [entry(CODE, PHONE, "OK"), null]]                                                 || "entry 2: an account must be an object"
        [accounts: [[phoneNumber: PHONE, endResult: "OK"]]]                                          || "entry 1: nationalIdentityNumber must not be null"
        [accounts: [[nationalIdentityNumber: CODE, endResult: "OK"]]]                                || "entry 1: phoneNumber must not be null"
        [accounts: [entry(CODE, PHONE, "OK"), entry(LT_CODE.substring(1), LT_PHONE, "OK")]]          || "entry 2: nationalIdentityNumber must contain of 11 digits"
        [accounts: [entry(CODE, PHONE.substring(1), "OK")]]                                          || "entry 1: phoneNumber must contain of + and numbers(8-30)"
        [accounts: [entry(CODE, PHONE, null)]]                                                       || "entry 1: endResult must not be null"
        [accounts: [entry(CODE, PHONE, "ok")]]                                                       || "entry 1: endResult allowed values are: OK, TIMEOUT, NOT_MID_CLIENT, USER_CANCELLED, SIGNATURE_HASH_MISMATCH, PHONE_ABSENT, DELIVERY_ERROR, SIM_ERROR"
        [accounts: [entry(CODE, PHONE, "OK", [givenName: "MARI\n"]), entry(LT_CODE, LT_PHONE, "OK", [surname: "MARI\tTAMM"])]] || "entry 2: surname must not contain control characters"
        [accounts: [entry(CODE, PHONE, "OK"), entry(OK_CODE, OK_PHONE, "TIMEOUT", [givenName: "MARI"])]] || "entry 2: The name of a built-in account cannot be changed"
        [accounts: [entry(OK_CODE, OK_PHONE, "TIMEOUT", [ca: AdminAccountsSpec.OTHER_CA])]]          || "entry 1: The CA of a built-in account cannot be changed"
        [accounts: [entry(CODE, PHONE, "OK", [ca: "community/other"])]]                              || "entry 1: ca must be the name of a CA: letters, digits, '.', '_' and '-'"
        [accounts: [entry(CODE, PHONE, "OK", [ca: 2016])]]                                           || 'the file is not JSON of the form {"accounts":[{...}]} with strings for members'
        [accounts: [entry(CODE, PHONE, "OK"), entry(LT_CODE, LT_PHONE, "OK"), entry(CODE, PHONE, "TIMEOUT")]] || "entry 3 names the pair of entry 1"
        [accounts: [entry(OK_CODE, OK_PHONE, "OK"), entry(OK_CODE, OK_PHONE, "OK")]]                 || "entry 2 names the pair of entry 1"
    }

    def "the mock does not start with a file that is not there"() {
        when:
        startMock(accountsFile: directory.resolve("none.json").toString())

        then:
        def e = thrown(AccountsFile.RefusedException)
        e.message == "ACCOUNTS_FILE ${directory.resolve("none.json")}: the file cannot be read (NoSuchFileException)"
        app == null
    }

    def "the mock does not start with a directory for a file"() {
        when:
        startMock(accountsFile: directory.toString())

        then:
        def e = thrown(AccountsFile.RefusedException)
        e.message == "ACCOUNTS_FILE ${directory}: the path is a directory, not a file"
    }

    def "the mock does not start with a value that is no path"() {
        when:
        startMock(accountsFile: "accounts\u0000.json")

        then:
        def e = thrown(AccountsFile.RefusedException)
        e.message.startsWith("ACCOUNTS_FILE accounts\u0000.json: this is not a path (")
    }
}
