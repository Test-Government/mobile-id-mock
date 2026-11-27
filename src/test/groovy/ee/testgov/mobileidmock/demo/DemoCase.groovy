package ee.testgov.mobileidmock.demo

import java.security.MessageDigest

/**
 * One probe of the service: a named sequence of requests about one {@link Persona}. The same list is
 * sent to SK's DEMO (to harvest fixtures and to check them for drift) and to the mock (to compare it
 * with the fixtures), so a case describes requests only, never answers, and its requests name the user
 * by placeholder ({@link Template}), never by number.
 */
class DemoCase {

    /** A request. {@code {sessionID}} in the path stands for the session the case's last init answered with. */
    static class Step {
        String method
        String path
        Map body
        /** Greater than 1 for a status poll: repeat while the answer is RUNNING, at most this many times. */
        int repeatWhileRunning = 1
    }

    String name
    Persona persona
    /** Core cases make up the scheduled check; the rest are sent on a full check and on a harvest. */
    boolean core
    /** A case that measures the service (long-poll bounds); its answers are not replayed against the mock. */
    boolean measurement
    List<Step> steps = []

    int maxRequests() { steps.sum { it.repeatWhileRunning } as int }

    /** Whether the case ends with a signature that can be verified: an OK signing or authentication. */
    boolean isSigned() { name.contains("-ok-") && steps.size() > 1 }

    // ---------------------------------------------------------------- the cases

    static final Map RP = [relyingPartyUUID: "00000000-0000-0000-0000-000000000000", relyingPartyName: "DEMO"]
    static final Map USER = RP + [phoneNumber: Template.PHONE_NUMBER, nationalIdentityNumber: Template.NATIONAL_IDENTITY_NUMBER]

    static List<DemoCase> all() {
        List<DemoCase> cases = []
        def core = { String name, Persona persona, List<Step> steps -> cases << new DemoCase(name: name, persona: persona, core: true, steps: steps) }
        def add = { String name, Persona persona, List<Step> steps -> cases << new DemoCase(name: name, persona: persona, steps: steps) }
        def measure = { String name, Persona persona, List<Step> steps -> cases << new DemoCase(name: name, persona: persona, measurement: true, steps: steps) }
        def anyone = Persona.EIDQ_2021E

        core("version", anyone, [get("/version")])

        // --- certificate ---
        core("certificate-ok-eidq2021e", Persona.EIDQ_2021E, [certificate()])
        add("certificate-ok-eidq2021e-lt", Persona.EIDQ_2021E_LT, [certificate()])
        add("certificate-ok-eidsk2016", Persona.EID_SK_2016, [certificate()])
        add("certificate-ok-esteidsk2015", Persona.ESTEID_SK_2015, [certificate()])
        add("certificate-ok-rsa", Persona.RSA_ONLY, [certificate()])
        core("certificate-not-mid-client", Persona.NOT_MID_CLIENT, [certificate()])
        add("certificate-user-cancelled", Persona.USER_CANCELLED, [certificate()])
        add("certificate-mismatched-pair", Persona.MISMATCHED_PAIR, [certificate()])

        // --- signing and authentication, OK: the certificate first, so the signature can be verified ---
        core("signature-ok-eidq2021e-sha256", Persona.EIDQ_2021E, [certificate()] + session("signature", "SHA256"))
        add("signature-ok-eidq2021e-sha384", Persona.EIDQ_2021E, [certificate()] + session("signature", "SHA384"))
        add("signature-ok-esteidsk2015-sha512", Persona.ESTEID_SK_2015, [certificate()] + session("signature", "SHA512"))
        add("signature-ok-rsa-sha256", Persona.RSA_ONLY, [certificate()] + session("signature", "SHA256"))
        core("authentication-ok-eidq2021e-sha256", Persona.EIDQ_2021E, session("authentication", "SHA256"))
        add("authentication-ok-rsa-sha512", Persona.RSA_ONLY, session("authentication", "SHA512"))

        // --- the other session results ---
        core("signature-user-cancelled", Persona.USER_CANCELLED, session("signature", "SHA256"))
        add("authentication-user-cancelled", Persona.USER_CANCELLED, session("authentication", "SHA256"))
        add("signature-not-mid-client", Persona.NOT_MID_CLIENT, session("signature", "SHA256"))
        add("signature-delivery-error", Persona.DELIVERY_ERROR, session("signature", "SHA256"))
        add("signature-signature-hash-mismatch", Persona.SIGNATURE_HASH_MISMATCH, session("signature", "SHA256"))
        add("signature-sim-error", Persona.SIM_ERROR, session("signature", "SHA256"))
        add("signature-phone-absent", Persona.PHONE_ABSENT, session("signature", "SHA256"))
        add("signature-timeout", Persona.TIMEOUT, session("signature", "SHA256", 60000, 4))
        add("signature-mismatched-pair", Persona.MISMATCHED_PAIR, session("signature", "SHA256"))

        // --- errors: one request each ---
        core("error-certificate-missing-relying-party-uuid", anyone, [post("/certificate", without(USER, "relyingPartyUUID"))])
        core("error-certificate-wrong-relying-party-uuid", anyone, [post("/certificate", USER + [relyingPartyUUID: "11111111-1111-1111-1111-111111111111"])])
        add("error-certificate-wrong-relying-party-name", anyone, [post("/certificate", USER + [relyingPartyName: "NOT-DEMO"])])
        add("certificate-relying-party-name-lower-case", anyone, [post("/certificate", USER + [relyingPartyName: "demo"])])
        add("error-certificate-missing-relying-party-name", anyone, [post("/certificate", without(USER, "relyingPartyName"))])
        add("error-certificate-missing-phone-number", anyone, [post("/certificate", without(USER, "phoneNumber"))])
        add("error-certificate-missing-national-identity-number", anyone, [post("/certificate", without(USER, "nationalIdentityNumber"))])
        add("error-certificate-phone-number-format", anyone, [post("/certificate", USER + [phoneNumber: Template.PHONE_NUMBER_WITHOUT_PLUS])])
        add("error-certificate-national-identity-number-format", anyone, [post("/certificate", USER + [nationalIdentityNumber: Template.NATIONAL_IDENTITY_NUMBER_TEN_DIGITS])])
        add("error-certificate-empty-body", anyone, [post("/certificate", [:])])
        add("error-certificate-method-not-allowed", anyone, [get("/certificate")])
        core("error-signature-hash-length", anyone, [post("/signature", sign("SHA256") + [hashType: "SHA512"])])
        add("error-signature-hash-not-base64", anyone, [post("/signature", sign("SHA256") + [hash: "not base64!"])])
        add("error-signature-missing-hash", anyone, [post("/signature", without(sign("SHA256"), "hash"))])
        add("error-signature-missing-hash-type", anyone, [post("/signature", without(sign("SHA256"), "hashType"))])
        add("error-signature-missing-language", anyone, [post("/signature", without(sign("SHA256"), "language"))])
        add("error-signature-unknown-hash-type", anyone, [post("/signature", sign("SHA256") + [hashType: "SHA1"])])
        add("error-signature-unknown-language", anyone, [post("/signature", sign("SHA256") + [language: "FIN"])])
        add("error-signature-display-text-too-long", anyone, [post("/signature", sign("SHA256") + [displayText: "x" * 101])])
        add("error-signature-display-text-ucs2-too-long", anyone, [post("/signature", sign("SHA256") + [displayText: "õ" * 51, displayTextFormat: "UCS-2"])])
        add("error-signature-unknown-display-text-format", anyone, [post("/signature", sign("SHA256") + [displayText: "x", displayTextFormat: "UTF-8"])])
        add("error-signature-wrong-relying-party-uuid", anyone, [post("/signature", sign("SHA256") + [relyingPartyUUID: "11111111-1111-1111-1111-111111111111"])])
        core("error-unknown-session", anyone, [get("/signature/session/00000000-0000-0000-0000-000000000000?timeoutMs=1000")])
        add("error-session-of-the-other-flow", Persona.USER_CANCELLED, [post("/authentication", sign("SHA256")),
                                                                         get("/signature/session/{sessionID}?timeoutMs=1000")])

        // --- measurement: how long a RUNNING session holds a poll with a tiny, no and a non-numeric timeoutMs.
        //     On the number whose session runs longest (about 15 s on DEMO; its TIMEOUT number ends after 1.5 s). ---
        measure("long-poll-bounds", Persona.RSA_ONLY, [post("/signature", sign("SHA256")),
                                                       get("/signature/session/{sessionID}?timeoutMs=1"),
                                                       get("/signature/session/{sessionID}"),
                                                       get("/signature/session/{sessionID}?timeoutMs=abc")])
        cases
    }

    // ---------------------------------------------------------------- request building

    static Step get(String path) { new Step(method: "GET", path: path) }

    static Step post(String path, Map body) { new Step(method: "POST", path: path, body: body) }

    static Step certificate() { post("/certificate", USER) }

    /** Init of the flow, then its status poll. */
    static List<Step> session(String flow, String hashType, int timeoutMs = 20000, int maxPolls = 3) {
        [post("/${flow}", sign(hashType)),
         new Step(method: "GET", path: "/${flow}/session/{sessionID}?timeoutMs=${timeoutMs}", repeatWhileRunning: maxPolls)]
    }

    static Map sign(String hashType) {
        USER + [hash: Base64.encoder.encodeToString(hash(hashType)), hashType: hashType, language: "ENG"]
    }

    /** The hash every probe submits: of a fixed text, so a signature can be verified whoever made it. */
    static byte[] hash(String hashType) {
        MessageDigest.getInstance(hashType.replace("SHA", "SHA-")).digest("mobile-id-mock probe".bytes)
    }

    private static Map without(Map body, String field) { body.findAll { it.key != field } }
}
