package ee.testgov.mobileidmock

/** 400 and 401, with the messages of the DEMO service (see DemoFixtureSpec for the comparison with what it answered). */
class RequestValidationSpec extends MockSpec {

    def "#flow without #field is 400 with error, time and traceId"() {
        given:
        startMock()

        when:
        def response = postJson("${BASE}/${flow}", sessionRequest(OK_PHONE, OK_CODE, [(field): null]))

        then:
        response.statusCode() == 400
        response.jsonPath().getMap("").keySet() == ["error", "time", "traceId"] as Set
        response.jsonPath().getString("error").contains(field)

        where:
        [flow, field] << [["signature", "authentication"],
                          ["relyingPartyUUID", "relyingPartyName", "phoneNumber", "nationalIdentityNumber", "hash", "hashType", "language"]].combinations()
    }

    def "certificate request without #field is 400"() {
        given:
        startMock()
        def body = [relyingPartyUUID: "00000000-0000-0000-0000-000000000000", relyingPartyName: "DEMO",
                    phoneNumber     : OK_PHONE, nationalIdentityNumber: OK_CODE]
        body.remove(field)

        expect:
        postJson("${BASE}/certificate", body).statusCode() == 400

        where:
        field << ["relyingPartyUUID", "relyingPartyName", "phoneNumber", "nationalIdentityNumber"]
    }

    def "#description is 400: #error"() {
        given:
        startMock()

        when:
        def response = postJson("${BASE}/signature", sessionRequest(OK_PHONE, OK_CODE, overrides))

        then:
        response.statusCode() == 400
        response.jsonPath().getString("error") == error

        where:
        description                       | overrides                                                 || error
        "a hash that is not Base64"       | [hash: "not base64!"]                                     || "hash must be valid Base64 string with length between 44 and 88"
        "a hash too short for any type"   | [hash: "c2hvcnQ="]                                        || "hash must be valid Base64 string with length between 44 and 88"
        "a SHA-256 hash sent as SHA512"   | [hashType: "SHA512"]                                      || "The length of the hash must match the type of hash"
        "an unknown hash type"            | [hashType: "SHA1"]                                        || "Unknown hashType 'SHA1'"
        "an unknown language"             | [language: "FIN"]                                         || "Unknown language 'FIN'"
        "a phone number without +"        | [phoneNumber: OK_PHONE.substring(1)]                      || "phoneNumber must contain of + and numbers(8-30)"
        "a 10-digit identity number"      | [nationalIdentityNumber: OK_CODE.substring(0, 10)]        || "nationalIdentityNumber must contain of 11 digits"
        "a display text of 101 GSM chars" | [displayText: "x" * 101]                                  || "displayText exceeded maximum allowed length (100 GSM-7 characters)"
        "a display text of 51 UCS chars"  | [displayText: "õ" * 51, displayTextFormat: "UCS-2"]       || "displayText exceeded maximum allowed length (50 UCS-2 characters)"
        "an unknown display text format"  | [displayText: "x", displayTextFormat: "UTF-8"]            || "Unknown displayTextFormat 'UTF-8'"
        "99 GSM chars and a two-septet one" | [displayText: "x" * 99 + "€"]                           || "displayText exceeded maximum allowed length (100 GSM-7 characters)"
        "51 two-septet GSM chars"         | [displayText: "[" * 51, displayTextFormat: "GSM-7"]       || "displayText exceeded maximum allowed length (100 GSM-7 characters)"
        "26 UCS chars of two units each"  | [displayText: "😀" * 26, displayTextFormat: "UCS-2"]      || "displayText exceeded maximum allowed length (50 UCS-2 characters)"
    }

    def "display texts at the limit are accepted"() {
        given:
        startMock()

        expect:
        postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE, overrides)).statusCode() == 200

        where:
        overrides << [[displayText: "x" * 100], [displayText: "õ" * 50, displayTextFormat: "UCS-2"], [displayTextFormat: "GSM-7"],
                      [displayText: "x" * 98 + "€"], [displayText: "{" * 50, displayTextFormat: "GSM-7"],
                      [displayText: "😀" * 25, displayTextFormat: "UCS-2"], [displayText: "õ" * 100]]
    }

    def "relying party #uuid / #name is #status"() {
        given:
        startMock()

        when:
        def response = postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE, [relyingPartyUUID: uuid, relyingPartyName: name]))

        then:
        response.statusCode() == status
        status == 200 || response.jsonPath().getString("error") == "Failed to authorize user"

        where:
        uuid                                   | name    || status
        "00000000-0000-0000-0000-000000000000" | "DEMO"  || 200
        "00000000-0000-0000-0000-000000000000" | "demo"  || 200 // the name is case-insensitive
        "00000000-0000-0000-0000-000000000000" | "OTHER" || 401
        "11111111-1111-1111-1111-111111111111" | "DEMO"  || 401
    }

    def "#field as #value is 400: nothing is converted to a string"() {
        given:
        startMock()

        when:
        def response = postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE, [(field): value]))

        then:
        response.statusCode() == 400
        response.jsonPath().getString("error") == "Malformed request body"

        where:
        field                    | value
        "phoneNumber"            | 37200900007
        "nationalIdentityNumber" | 30001010070L
        "relyingPartyUUID"       | 0
        "relyingPartyName"       | true
        "hash"                   | 1.5
        "hashType"               | 256
        "language"               | false
        "displayText"            | 12
        "displayTextFormat"      | ["GSM-7"]
        "hash"                   | [value: HASH_SHA256]
    }

    def "a non-numeric timeoutMs is 400"() {
        given:
        startMock()
        def sessionId = postJson("${BASE}/signature", sessionRequest(CANCEL_PHONE, CANCEL_CODE)).jsonPath().getString("sessionID")

        expect:
        http().get("${BASE}/signature/session/${sessionId}?timeoutMs=abc").statusCode() == 400
    }
}
