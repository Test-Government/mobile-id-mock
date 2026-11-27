package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.TestCertificateProvider
import spock.util.concurrent.PollingConditions

/** What the mock logs about whom: an account by its number, and no phone or identity number of any request. */
class LoggingSpec extends MockSpec {

    static final String NOBODY_PHONE = "+37255500123"
    static final String NOBODY_CODE = "49001010007"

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

    private String log() { captured.toString("UTF-8") }
}
