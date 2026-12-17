package ee.testgov.mobileidmock

import ee.testgov.mobileidmock.demo.Template
import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.CertificateProvider
import ee.testgov.mobileidmock.pki.PersonName
import ee.testgov.mobileidmock.pki.TestCertificateProvider
import io.restassured.http.ContentType
import io.restassured.response.Response

import java.time.Duration

/**
 * The routes under {@code /admin/accounts} (docs/adr/0012): the bytes of their answers, what an added
 * account does in the API, and what is refused. The pairs are made by the rule of the mock's own
 * accounts with a number above 11, so none is a built-in account's and none is anybody's.
 */
class AdminAccountsSpec extends MockSpec {

    static final String PHONE = "+37200900012"
    static final String CODE = code("3000101012")
    static final String LT_PHONE = "+37000900013"
    static final String LT_CODE = code("3000101513")

    /** A name a CA of the PKI could have. No PKI is asked in this spec. */
    static final String OTHER_CA = "community-other.2016_x"

    static final String ERROR = '{"error":"%s","time":"{time}","traceId":"{traceId}"}'
    static final String NAMES = '"givenName":"TESTER ÕIE","surname":"MOCK-ŽŠ TESTING"'

    static String code(String firstTenDigits) { firstTenDigits + TestAccounts.checkDigit(firstTenDigits) }

    static String path(String nationalIdentityNumber, String phoneNumber) { "/admin/accounts/${nationalIdentityNumber}/${phoneNumber}" }

    Response put(String nationalIdentityNumber, String phoneNumber, Map body) {
        http().contentType(ContentType.JSON).body(body).put(path(nationalIdentityNumber, phoneNumber))
    }

    String error(Response response) { Template.reduce(new String(response.asByteArray(), "UTF-8"), WireFormatSpec.OK).body }

    String resultOfSession(String phoneNumber, String nationalIdentityNumber) {
        def id = postJson("${BASE}/signature", sessionRequest(phoneNumber, nationalIdentityNumber)).jsonPath().getString("sessionID")
        http().get("${BASE}/signature/session/${id}").jsonPath().getString("result")
    }

    def "an added account is answered with a label of the mock's making, the names of the built-in accounts and builtIn false"() {
        given:
        startMock()

        when:
        def first = put(CODE, PHONE, [endResult: "USER_CANCELLED"])
        def second = put(LT_CODE, LT_PHONE, [endResult: "OK", givenName: "MARI-LIIS", surname: "O'TESTER"])

        then:
        first.statusCode() == 200
        new String(first.asByteArray(), "UTF-8") == '{"label":"A1 EE","nationalIdentityNumber":"' + CODE + '","phoneNumber":"' + PHONE +
                '","endResult":"USER_CANCELLED",' + NAMES + ',"builtIn":false}'
        WireFormatSpec.jsonHeaders(first)

        and: "the country of the label follows the calling code, and the number counts up"
        new String(second.asByteArray(), "UTF-8") == '{"label":"A2 LT","nationalIdentityNumber":"' + LT_CODE + '","phoneNumber":"' + LT_PHONE +
                '","endResult":"OK","givenName":"MARI-LIIS","surname":"O\'TESTER","builtIn":false}'

        and: "GET of the pair answers the same bytes"
        http().get(path(CODE, PHONE)).asByteArray() == first.asByteArray()
    }

    def "a name that is absent, null or blank is the built-in accounts' name"() {
        given:
        startMock()

        expect:
        put(CODE, PHONE, [endResult: "OK"] + names).jsonPath().getString("givenName") == TestAccounts.GIVEN_NAME
        http().get(path(CODE, PHONE)).jsonPath().getString("surname") == TestAccounts.SURNAME

        where:
        names << [[:], [givenName: null, surname: null], [givenName: "", surname: "  "]]
    }

    def "the list is the 22 built-in accounts and then the added ones in the order of adding"() {
        given:
        startMock()
        put(LT_CODE, LT_PHONE, [endResult: "TIMEOUT"])
        put(CODE, PHONE, [endResult: "OK"])

        when:
        def response = http().get("/admin/accounts")
        def accounts = response.jsonPath().getList("accounts")

        then:
        accounts.size() == 24
        accounts[0..21]*.label == new TestAccounts().all()*.label()
        accounts[0..21].every { it.builtIn == true }
        accounts[22..23]*.label == ["A1 LT", "A2 EE"]
        accounts[22..23].every { it.builtIn == false }
        WireFormatSpec.jsonHeaders(response)

        and: "the bytes: one object with one member, every account as it is answered alone, no whitespace"
        String text = new String(response.asByteArray(), "UTF-8")
        text.startsWith('{"accounts":[{"label":"01 EE","nationalIdentityNumber":"30001010015","phoneNumber":"+37200900001","endResult":"OK",' +
                NAMES + ',"builtIn":true},{"label":"01 LT",')
        text.endsWith(',' + new String(http().get(path(CODE, PHONE)).asByteArray(), "UTF-8") + ']}')
    }

    def "a built-in account is answered by GET"() {
        given:
        startMock()

        expect:
        new String(http().get(path("30001010070", "+37200900007")).asByteArray(), "UTF-8") ==
                '{"label":"07 EE","nationalIdentityNumber":"30001010070","phoneNumber":"+37200900007","endResult":"USER_CANCELLED",' +
                NAMES + ',"builtIn":true}'
    }

    def "a session and a certificate request of an added account are those of a built-in one that ends as #endResult"() {
        given:
        startMock(certs: new TestCertificateProvider())
        put(CODE, PHONE, [endResult: endResult])

        expect:
        resultOfSession(PHONE, CODE) == endResult
        postJson("${BASE}/certificate", sessionRequest(PHONE, CODE)).jsonPath().getString("result") == certificate

        and: "the pair is the account: the phone number with another identity number is nobody"
        resultOfSession(PHONE, LT_CODE) == "NOT_MID_CLIENT"

        where:
        endResult        || certificate
        "OK"             || "OK"
        "USER_CANCELLED" || "OK"
        "NOT_MID_CLIENT" || "NOT_FOUND"
    }

    def "the certificate of an added account is asked for under its name and the country of its calling code"() {
        given:
        def asked = []
        def certs = new TestCertificateProvider()
        startMock(certs: { ca, country, code, type, PersonName name ->
            asked << [ca, country, code, name.givenName(), name.surname()]
            certs.forIdentity(ca, country, code, type, name)
        } as CertificateProvider)
        put(LT_CODE, LT_PHONE, [endResult: "OK", givenName: "MARI-LIIS", surname: "O'TESTER"])

        when:
        def response = postJson("${BASE}/certificate", sessionRequest(LT_PHONE, LT_CODE))

        then:
        response.jsonPath().getString("result") == "OK"
        asked == [[null, "LT", LT_CODE, "MARI-LIIS", "O'TESTER"]]
    }

    def "an account that names a CA is answered with it, and its certificates are asked for under that CA: the signing and the authentication one"() {
        given:
        def asked = []
        def certs = new TestCertificateProvider()
        startMock(certs: { ca, country, code, type, PersonName name ->
            asked << [ca, country, code, type.path()]
            certs.forIdentity(ca, country, code, type, name)
        } as CertificateProvider)

        when:
        def added = put(CODE, PHONE, [endResult: "OK", ca: "  " + OTHER_CA + " "])
        def other = put(LT_CODE, LT_PHONE, [endResult: "OK"])

        then: "the member stands before builtIn, and an account without a CA has no such member"
        new String(added.asByteArray(), "UTF-8") == '{"label":"A1 EE","nationalIdentityNumber":"' + CODE + '","phoneNumber":"' + PHONE +
                '","endResult":"OK",' + NAMES + ',"ca":"' + OTHER_CA + '","builtIn":false}'
        !new String(other.asByteArray(), "UTF-8").contains('"ca"')
        http().get(path(CODE, PHONE)).jsonPath().getString("ca") == OTHER_CA
        http().get("/admin/accounts").jsonPath().getList("accounts")*.ca.findAll() == [OTHER_CA]

        when:
        def certificate = postJson("${BASE}/certificate", sessionRequest(PHONE, CODE))
        def id = postJson("${BASE}/authentication", sessionRequest(PHONE, CODE)).jsonPath().getString("sessionID")
        def authentication = http().get("${BASE}/authentication/session/${id}")
        postJson("${BASE}/certificate", sessionRequest(LT_PHONE, LT_CODE))
        postJson("${BASE}/certificate", sessionRequest(OK_PHONE, OK_CODE))

        then:
        certificate.jsonPath().getString("result") == "OK"
        authentication.jsonPath().getString("result") == "OK"
        asked == [[OTHER_CA, "EE", CODE, "sign"], [OTHER_CA, "EE", CODE, "auth"], [null, "LT", LT_CODE, "sign"], [null, "EE", OK_CODE, "sign"]]
    }

    def "an account that is replaced without a CA has none, and a blank one is none: #body"() {
        given:
        startMock()
        put(CODE, PHONE, [endResult: "OK", ca: OTHER_CA])

        when:
        def replaced = put(CODE, PHONE, body)

        then:
        !new String(replaced.asByteArray(), "UTF-8").contains('"ca"')
        http().get(path(CODE, PHONE)).jsonPath().getString("ca") == null

        where:
        body << [[endResult: "OK"], [endResult: "OK", ca: null], [endResult: "OK", ca: ""], [endResult: "OK", ca: "  "]]
    }

    def "a CA whose name the PKI could not have is refused, and so is any CA for a built-in account: #ca"() {
        given:
        startMock()

        when:
        def added = put(CODE, PHONE, [endResult: "OK", ca: ca])
        def builtIn = put(OK_CODE, OK_PHONE, [endResult: "TIMEOUT", ca: OTHER_CA])

        then:
        added.statusCode() == 400
        error(added) == String.format(ERROR, "ca must be the name of a CA: letters, digits, '.', '_' and '-'")
        http().get(path(CODE, PHONE)).statusCode() == 404

        and:
        builtIn.statusCode() == 400
        error(builtIn) == String.format(ERROR, "The CA of a built-in account cannot be changed")
        http().get(path(OK_CODE, OK_PHONE)).jsonPath().getString("endResult") == "OK"

        where:
        ca << ["community/other", "community other", "../cas", "community-other?country=LT", "ÕIE", "a\nb", "..", "."]
    }

    def "a CA that is not a string is a body that cannot be read"() {
        given:
        startMock()

        expect:
        put(CODE, PHONE, [endResult: "OK", ca: 2016]).statusCode() == 400
        http().get(path(CODE, PHONE)).statusCode() == 404
    }

    def "PUT of the pair of an added account replaces it and keeps its label; a session that exists is not changed"() {
        given:
        startMock(delay: Duration.ofMillis(300))
        put(CODE, PHONE, [endResult: "USER_CANCELLED"])
        def open = postJson("${BASE}/signature", sessionRequest(PHONE, CODE)).jsonPath().getString("sessionID")

        when:
        def replaced = put(CODE, PHONE, [endResult: "SIM_ERROR", givenName: "OTHER"])

        then:
        replaced.jsonPath().getString("label") == "A1 EE"
        replaced.jsonPath().getString("endResult") == "SIM_ERROR"
        replaced.jsonPath().getString("givenName") == "OTHER"
        http().get("/admin/accounts").jsonPath().getList("accounts").size() == 23

        and:
        http().get("${BASE}/signature/session/${open}").jsonPath().getString("result") == "USER_CANCELLED"
        resultOfSession(PHONE, CODE) == "SIM_ERROR"

        and: "the next account that is added has the next number"
        put(LT_CODE, LT_PHONE, [endResult: "OK"]).jsonPath().getString("label") == "A2 LT"
    }

    def "DELETE removes an added account and answers it; after that the pair is nobody's"() {
        given:
        startMock()
        def added = put(CODE, PHONE, [endResult: "USER_CANCELLED"])

        when:
        def removed = http().delete(path(CODE, PHONE))

        then:
        removed.statusCode() == 200
        removed.asByteArray() == added.asByteArray()
        WireFormatSpec.jsonHeaders(removed)
        resultOfSession(PHONE, CODE) == "NOT_MID_CLIENT"

        and: "a second DELETE and a GET find no account"
        [http().delete(path(CODE, PHONE)), http().get(path(CODE, PHONE))].every {
            it.statusCode() == 404 && error(it) == String.format(ERROR, "Account does not exist") && WireFormatSpec.jsonHeaders(it)
        }

        and: "a number is not used twice"
        put(CODE, PHONE, [endResult: "OK"]).jsonPath().getString("label") == "A2 EE"
    }

    def "reset removes every added account and answers the list of the built-in ones"() {
        given:
        startMock()
        put(CODE, PHONE, [endResult: "OK"])
        put(LT_CODE, LT_PHONE, [endResult: "OK"])
        def builtIn = new TestAccounts().all()*.label()

        when:
        def response = http().post("/admin/accounts/reset")

        then:
        response.statusCode() == 200
        response.jsonPath().getList("accounts")*.label == builtIn
        WireFormatSpec.jsonHeaders(response)
        http().get("/admin/accounts").asByteArray() == response.asByteArray()
        resultOfSession(PHONE, CODE) == "NOT_MID_CLIENT"

        and: "with nothing added it answers the same"
        http().post("/admin/accounts/reset").asByteArray() == response.asByteArray()
    }

    def "PUT of the pair of a built-in account gives it another result: it keeps its label, place and name and stays built in"() {
        given:
        startMock(delay: Duration.ofMillis(300), certs: new TestCertificateProvider())
        def open = postJson("${BASE}/signature", sessionRequest("+37200900001", "30001010015")).jsonPath().getString("sessionID")

        when:
        def replaced = put("30001010015", "+37200900001", [endResult: "USER_CANCELLED", givenName: " ${TestAccounts.GIVEN_NAME} ".toString()])

        then:
        replaced.statusCode() == 200
        new String(replaced.asByteArray(), "UTF-8") == '{"label":"01 EE","nationalIdentityNumber":"30001010015","phoneNumber":"+37200900001",' +
                '"endResult":"USER_CANCELLED",' + NAMES + ',"builtIn":true}'
        http().get(path("30001010015", "+37200900001")).asByteArray() == replaced.asByteArray()

        and: "the list has it where it was, and no account more"
        def accounts = http().get("/admin/accounts").jsonPath().getList("accounts")
        accounts.size() == 22
        accounts[0].label == "01 EE"
        accounts[0].endResult == "USER_CANCELLED"

        and: "a session that exists is not changed, a new one ends as the account now does"
        http().get("${BASE}/signature/session/${open}").jsonPath().getString("result") == "OK"
        resultOfSession("+37200900001", "30001010015") == "USER_CANCELLED"

        and: "the next account that is added is A1: a built-in one takes no number"
        put(CODE, PHONE, [endResult: "OK"]).jsonPath().getString("label") == "A1 EE"
    }

    def "the name of a built-in account is not changed: #names"() {
        given:
        startMock()

        when:
        def response = put("30001010015", "+37200900001", [endResult: "TIMEOUT"] + names)

        then:
        response.statusCode() == 400
        error(response) == String.format(ERROR, "The name of a built-in account cannot be changed")
        WireFormatSpec.jsonHeaders(response, ["Connection"])
        response.header("Connection") == "close"

        and: "nor its result by the request that was refused"
        http().get(path("30001010015", "+37200900001")).jsonPath().getString("endResult") == "OK"

        where:
        names << [[givenName: "OTHER"], [surname: "OTHER"], [givenName: "OTHER", surname: TestAccounts.SURNAME]]
    }

    def "a name is kept without the white space around it, and one with a control character is refused: #member"() {
        given:
        startMock()

        when:
        def kept = put(CODE, PHONE, [endResult: "OK", (member): "  MARI LIIS\t"])
        def refused = put(LT_CODE, LT_PHONE, [endResult: "OK", (member): "MARI\nLIIS"])

        then:
        kept.jsonPath().getString(member) == "MARI LIIS"
        refused.statusCode() == 400
        error(refused) == String.format(ERROR, member + " must not contain control characters")
        http().get(path(LT_CODE, LT_PHONE)).statusCode() == 404

        where:
        member << ["givenName", "surname"]
    }

    def "a built-in account that is given the result it was built with is as built"() {
        given:
        startMock()
        def built = http().get(path("30001010015", "+37200900001"))
        put("30001010015", "+37200900001", [endResult: "TIMEOUT"])

        expect:
        put("30001010015", "+37200900001", [endResult: "OK"]).asByteArray() == built.asByteArray()
    }

    def "DELETE sets a built-in account back to what it was built as and answers it, changed or not"() {
        given:
        startMock(certs: new TestCertificateProvider())
        def built = http().get(path("30001010015", "+37200900001"))
        put("30001010015", "+37200900001", [endResult: "TIMEOUT"])

        when:
        def first = http().delete(path("30001010015", "+37200900001"))
        def second = http().delete(path("30001010015", "+37200900001"))

        then:
        [first, second].every { it.statusCode() == 200 && it.asByteArray() == built.asByteArray() && WireFormatSpec.jsonHeaders(it) }
        http().get(path("30001010015", "+37200900001")).asByteArray() == built.asByteArray()
        resultOfSession("+37200900001", "30001010015") == "OK"
        http().get("/admin/accounts").jsonPath().getList("accounts").size() == 22
    }

    def "reset sets every built-in account back to what it was built as"() {
        given:
        startMock(certs: new TestCertificateProvider())
        def built = http().get("/admin/accounts")
        put("30001010015", "+37200900001", [endResult: "TIMEOUT"])
        put("30001010070", "+37200900007", [endResult: "OK"])
        put(CODE, PHONE, [endResult: "OK"])

        when:
        def response = http().post("/admin/accounts/reset")

        then:
        response.statusCode() == 200
        response.asByteArray() == built.asByteArray()
        http().get("/admin/accounts").asByteArray() == built.asByteArray()
        resultOfSession("+37200900001", "30001010015") == "OK"
    }

    def "a pair the API would refuse is refused with the API's message: #method #code / #phone"() {
        given:
        startMock()

        when:
        def response = http().contentType(ContentType.JSON).body([endResult: "OK"]).request(method, path(code, phone))

        then:
        response.statusCode() == 400
        error(response) == String.format(ERROR, message)

        where:
        [method, [code, phone, message]] << [["GET", "PUT", "DELETE"],
                                             [["3000101012", PHONE, "nationalIdentityNumber must contain of 11 digits"],
                                              ["3000101012x", PHONE, "nationalIdentityNumber must contain of 11 digits"],
                                              [CODE, "37200900012", "phoneNumber must contain of + and numbers(8-30)"],
                                              [CODE, "+3720090", "phoneNumber must contain of + and numbers(8-30)"],
                                              [PHONE, CODE, "phoneNumber must contain of + and numbers(8-30)"]]].combinations()
    }

    def "PUT is refused without an end result of the mock's: #body"() {
        given:
        startMock()

        when:
        def response = http().contentType(ContentType.JSON).body(body).put(path(CODE, PHONE))

        then:
        response.statusCode() == 400
        error(response) == String.format(ERROR, message)
        http().get(path(CODE, PHONE)).statusCode() == 404

        where:
        body                            || message
        '{}'                            || "endResult must not be null"
        '{"endResult":null}'            || "endResult must not be null"
        '{"endResult":"RUNNING"}'       || "endResult allowed values are: OK, TIMEOUT, NOT_MID_CLIENT, USER_CANCELLED, SIGNATURE_HASH_MISMATCH, PHONE_ABSENT, DELIVERY_ERROR, SIM_ERROR"
        '{"endResult":"ok"}'            || "endResult allowed values are: OK, TIMEOUT, NOT_MID_CLIENT, USER_CANCELLED, SIGNATURE_HASH_MISMATCH, PHONE_ABSENT, DELIVERY_ERROR, SIM_ERROR"
        ''                              || "Malformed request body"
        '[]'                            || "Malformed request body"
        '{"endResult":7}'               || "Malformed request body"
        '{"endResult":"OK","surname":1}' || "Malformed request body"
    }

    def "the + of the phone number is read as written and as %2B"() {
        given:
        startMock()

        when: "the path goes out as it is written here"
        def written = http().urlEncodingEnabled(false).contentType(ContentType.JSON).body('{"endResult":"OK"}')
                .put("/admin/accounts/${CODE}/${PHONE}")
        def encoded = http().urlEncodingEnabled(false).get("/admin/accounts/${CODE}/${PHONE.replace("+", "%2B")}")

        then:
        written.statusCode() == 200
        written.jsonPath().getString("phoneNumber") == PHONE
        encoded.asByteArray() == written.asByteArray()
        http().urlEncodingEnabled(false).delete("/admin/accounts/${CODE}/${PHONE.replace("+", "%2B")}").statusCode() == 200
    }

    def "HEAD is GET without the body, and a method a path does not have is 405: #method #path"() {
        given:
        startMock()

        when:
        def response = http().request(method, path)

        then:
        response.statusCode() == status
        response.header("Allow") == null

        where:
        method   | path                                           || status
        "HEAD"   | "/admin/accounts"                              || 200
        "HEAD"   | "/admin/accounts/30001010015/+37200900001"     || 200
        "POST"   | "/admin/accounts"                              || 405
        "POST"   | "/admin/accounts/30001010015/+37200900001"     || 405
        "GET"    | "/admin/accounts/reset"                        || 405
        "GET"    | "/admin"                                       || 404
    }
}
