package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.config.MockConfig
import ee.testgov.mobileidmock.demo.Template
import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.TestCertificateProvider
import spock.lang.TempDir
import spock.util.concurrent.PollingConditions

import java.nio.file.Files
import java.nio.file.Path
import java.time.Duration

/** What the mock logs about whom: an account by its number, and no phone or identity number of any request. */
class LoggingSpec extends MockSpec {

    static final String NOBODY_PHONE = "+37255500123"
    static final String NOBODY_CODE = "49001010007"

    @TempDir
    Path directory

    PrintStream original = System.out
    ByteArrayOutputStream captured = new ByteArrayOutputStream()

    def setup() { System.out = new PrintStream(captured, true, "UTF-8") }

    def cleanup() { System.out = original }

    def "a session is logged by account number, a pair that is no account as that, and no number of either"() {
        given:
        startMock(certs: new TestCertificateProvider())

        when: "sessions and certificate requests of an account and of a pair that is nobody's, valid and not"
        [[OK_PHONE, OK_CODE], [CANCEL_PHONE, CANCEL_CODE], [NOBODY_PHONE, NOBODY_CODE]].each { phone, code ->
            def id = postJson("${BASE}/signature", sessionRequest(phone, code)).jsonPath().getString("sessionID")
            http().get("${BASE}/signature/session/${id}")
            postJson("${BASE}/authentication", sessionRequest(phone, code))
            postJson("${BASE}/certificate", sessionRequest(phone, code))
            postJson("${BASE}/signature", sessionRequest(phone, code, [language: "FIN"]))
            postJson("${BASE}/signature", sessionRequest(phone, code, [relyingPartyName: "OTHER"]))
        }
        http().get("/health")
        new PollingConditions(timeout: 5).eventually { assert log().contains("GET /health -> 200") }

        then:
        log().contains("SIGNATURE session ")
        log().contains(" of account 01 EE resolved to OK")
        log().contains(" of account 07 EE resolved to USER_CANCELLED")
        log().contains(" of a pair that is not an account resolved to NOT_MID_CLIENT")

        and:
        ([NOBODY_PHONE, NOBODY_CODE] + new TestAccounts().all().collectMany { [it.phoneNumber(), it.nationalIdentityNumber()] }).every {
            !log().contains(it.replace("+", "")) && !log().contains(it.substring(0, 10))
        }
    }

    def "an added account and a changed built-in one are logged by label, and no number of them where their routes matched"() {
        given:
        startMock(certs: new TestCertificateProvider())
        String phone = AdminAccountsSpec.PHONE
        String code = AdminAccountsSpec.CODE
        String path = AdminAccountsSpec.path(code, phone)

        when: "the account is added, read, used, replaced and removed, and a request for it is refused"
        http().contentType("application/json").body('{"endResult":"OK"}').put(path)
        http().get(path)
        http().get("/admin/accounts")
        def id = postJson("${BASE}/signature", sessionRequest(phone, code)).jsonPath().getString("sessionID")
        http().get("${BASE}/signature/session/${id}")
        postJson("${BASE}/certificate", sessionRequest(phone, code))
        http().contentType("application/json").body('{"endResult":"TIMEOUT"}').put(path)
        http().contentType("application/json").body('{"endResult":"NONE"}').put(path)
        http().delete(path)
        http().delete(path)
        http().contentType("application/json").body('{"endResult":"OK"}').put(path)
        http().contentType("application/json").body('{"endResult":"TIMEOUT"}').put(AdminAccountsSpec.path(OK_CODE, OK_PHONE))
        http().delete(AdminAccountsSpec.path(OK_CODE, OK_PHONE))
        http().delete(AdminAccountsSpec.path(CANCEL_CODE, CANCEL_PHONE))
        http().contentType("application/json").body('{"endResult":"SIM_ERROR"}').put(AdminAccountsSpec.path(OK_CODE, OK_PHONE))
        http().post("/admin/accounts/reset")
        new PollingConditions(timeout: 5).eventually { assert log().contains("POST /admin/accounts/reset -> 200") }

        then:
        log().contains("account A1 EE is set and ends as OK")
        log().contains(" of account A1 EE resolved to OK")
        log().contains("account A1 EE is set and ends as TIMEOUT")
        log().contains("account A1 EE is removed")
        log().contains("account A2 EE is set and ends as OK")
        log().contains("account 01 EE is set and ends as TIMEOUT")
        log().contains("account 01 EE is set back and ends as OK")
        !log().contains("account 07 EE is set back")
        log().contains("1 added account(s) removed, 1 built-in account(s) set back")
        log().contains("PUT /admin/accounts/{nationalIdentityNumber}/{phoneNumber} -> 200")
        log().contains("PUT /admin/accounts/{nationalIdentityNumber}/{phoneNumber} -> 400")
        log().contains("DELETE /admin/accounts/{nationalIdentityNumber}/{phoneNumber} -> 404")

        and:
        [phone, code, OK_PHONE, OK_CODE].every { !log().contains(it.replace("+", "")) && !log().contains(it.substring(0, 10)) }
    }

    def "a request for an account that matched no route is logged with its path: a mistyped path and a method the route does not have"() {
        given:
        startMock()
        String path = AdminAccountsSpec.path(AdminAccountsSpec.CODE, AdminAccountsSpec.PHONE)

        when:
        http().post(path)
        http().get(path + "/more")
        new PollingConditions(timeout: 5).eventually { assert log().contains("/more -> 404") }

        then:
        log() =~ /POST \/admin\/accounts\/${AdminAccountsSpec.CODE}\/\S+ -> 405/
        log() =~ /GET \/admin\/accounts\/${AdminAccountsSpec.CODE}\/\S+\/more -> 404/
    }

    def "the accounts of a file are logged by label and count, and a file that is refused by the position of its entry: no number of either"() {
        given:
        String phone = AdminAccountsSpec.PHONE
        String code = AdminAccountsSpec.CODE
        Path file = directory.resolve("accounts.json")
        Path refused = directory.resolve("refused.json")
        Files.writeString(file, Template.JSON.writeValueAsString([accounts: [
                [nationalIdentityNumber: code, phoneNumber: phone, endResult: "USER_CANCELLED", givenName: "MARI"],
                [nationalIdentityNumber: OK_CODE, phoneNumber: OK_PHONE, endResult: "TIMEOUT"]]]))
        Files.writeString(refused, Template.JSON.writeValueAsString([accounts: [
                [nationalIdentityNumber: code, phoneNumber: phone, endResult: "OK"],
                [nationalIdentityNumber: code, phoneNumber: phone.substring(1), endResult: "OK"]]]))

        when: "a mock starts with the file, its account is used and the accounts are reset"
        startMock(accountsFile: file.toString())
        def id = postJson("${BASE}/signature", sessionRequest(phone, code)).jsonPath().getString("sessionID")
        http().get("${BASE}/signature/session/${id}")
        http().post("/admin/accounts/reset")
        new PollingConditions(timeout: 5).eventually { assert log().contains("POST /admin/accounts/reset -> 200") }

        and: "another is asked to start with the file that has a bad entry"
        String refusal = null
        try {
            Application.create(new MockConfig(0, "http://eid-test-pki:8082", "community-eidq2021e", Duration.ofSeconds(2),
                    MockConfig.DEMO_RP_UUID, MockConfig.DEMO_RP_NAME, Duration.ZERO, Duration.ofMinutes(5), Duration.ofSeconds(5),
                    refused.toString()), new TestCertificateProvider())
        } catch (AccountsFile.RefusedException e) {
            refusal = e.message
        }

        then:
        log().contains("2 account(s) read from ACCOUNTS_FILE ${file}")
        log().contains("account A1 EE is set and ends as USER_CANCELLED")
        log().contains("account 01 EE is set and ends as TIMEOUT")
        log().contains(" of account A1 EE resolved to USER_CANCELLED")
        log().contains("1 added account(s) removed, 1 built-in account(s) set back, 2 account(s) of ACCOUNTS_FILE set again")
        refusal == "ACCOUNTS_FILE ${refused}: entry 2: phoneNumber must contain of + and numbers(8-30)"

        and:
        [phone, code, OK_PHONE, OK_CODE].every {
            [log(), refusal].every { text -> !text.contains(it.replace("+", "")) && !text.contains(it.substring(0, 10)) }
        }
        !log().contains("MARI")
    }

    private String log() { captured.toString("UTF-8") }
}
