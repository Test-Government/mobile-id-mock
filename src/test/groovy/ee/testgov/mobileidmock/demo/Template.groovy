package ee.testgov.mobileidmock.demo

import com.fasterxml.jackson.core.JsonToken
import com.fasterxml.jackson.core.StreamReadFeature
import com.fasterxml.jackson.databind.JsonNode
import com.fasterxml.jackson.databind.ObjectMapper
import com.fasterxml.jackson.databind.json.JsonMapper

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException

/**
 * The placeholders of a fixture. A request is written with them and {@link #expand expanded} for the
 * user it is sent about; an answer is {@link #reduce reduced} to them, so that what is left is the answer
 * itself and not the user or the moment. A placeholder is exact: it replaces one value of one known
 * form in the raw text of the answer and touches nothing around it. A time, a trace id or a session id
 * that does not have the form stays where it is and shows up as a difference. The value of {@code cert}
 * and of {@code signature.value} never stays: one that cannot be read becomes a placeholder of its own
 * ({@link #NOT_A_CERTIFICATE}, {@link #NOT_A_SIGNATURE}), which is a difference just the same.
 */
class Template {

    // ---- the user: in requests and wherever an answer repeats them
    static final String PHONE_NUMBER = "{phoneNumber}"
    static final String NATIONAL_IDENTITY_NUMBER = "{nationalIdentityNumber}"
    /** The phone number without its plus sign, and the first ten digits of the identity number: two malformed requests. */
    static final String PHONE_NUMBER_WITHOUT_PLUS = "{phoneNumberWithoutPlus}"
    static final String NATIONAL_IDENTITY_NUMBER_TEN_DIGITS = "{nationalIdentityNumberTenDigits}"

    // ---- what differs from call to call, by the member of the JSON answer it is the value of
    /** {@code time}: local time without zone or fraction, {@code 2026-11-23T23:47:45}. */
    static final String TIME = "{time}"
    /** {@code traceId}: 32 lower-case hexadecimal digits. */
    static final String TRACE_ID = "{traceId}"
    /** {@code sessionID}: a UUID in lower case. Also in the path of a status request. */
    static final String SESSION_ID = "{sessionID}"
    /** {@code cert}: Base64 (standard alphabet, padded, one line) of a DER certificate; its profile is in the exchange's facts. */
    static final String CERTIFICATE = "{certificate}"
    /** {@code signature.value}: Base64 (standard alphabet, padded, one line); its length and scheme are in the exchange's facts. */
    static final String SIGNATURE = "{signature}"
    /** In place of a {@code cert} that is not Base64 of a certificate, and of a {@code signature.value} that is not Base64. */
    static final String NOT_A_CERTIFICATE = "{notACertificate}"
    static final String NOT_A_SIGNATURE = "{notASignature}"

    // ---- response headers
    /** {@code Date}: an RFC 1123 date. */
    static final String HTTP_DATE = "{httpDate}"
    /** {@code Set-Cookie}: never kept. */
    static final String COOKIE = "{cookie}"
    /** The value of a header that is not in {@link #HEADERS_KEPT}: only the header's name is kept. */
    static final String HEADER_VALUE = "{value}"

    /**
     * The response headers whose value is kept, by lower-case name: the ones that describe the answer or
     * how it was sent, none of which can carry a token or anything of a session. Of any other header only
     * the name is kept.
     */
    static final Set<String> HEADERS_KEPT = ["allow", "cache-control", "connection", "content-encoding", "content-language",
                                             "content-length", "content-type", "expires", "keep-alive", "pragma",
                                             "referrer-policy", "server", "strict-transport-security", "transfer-encoding",
                                             "vary", "x-content-type-options", "x-frame-options", "x-xss-protection"] as Set

    private static final Map<String, List> BY_MEMBER = [
            time     : [TIME, ~/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/],
            traceId  : [TRACE_ID, ~/[0-9a-f]{32}/],
            sessionID: [SESSION_ID, ~/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/]]

    /** Reads JSON as it is: members in their order, null as null, and no object with a member twice. */
    static final ObjectMapper JSON = JsonMapper.builder().enable(StreamReadFeature.STRICT_DUPLICATE_DETECTION).build()

    /** The bytes of a body as text. A body that is not UTF-8 is not guessed at. */
    static String text(byte[] body) {
        try {
            StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(body)).toString()
        } catch (CharacterCodingException e) {
            throw new IllegalStateException("the body is not UTF-8, so it cannot be kept as text", e)
        }
    }

    /** A request value (or any string of a template) with the user's own values in place of the placeholders. */
    static String expand(String template, Persona.Identity who) {
        template.replace(PHONE_NUMBER_WITHOUT_PLUS, who.phoneNumber.substring(1))
                .replace(NATIONAL_IDENTITY_NUMBER_TEN_DIGITS, who.nationalIdentityNumber.substring(0, 10))
                .replace(PHONE_NUMBER, who.phoneNumber)
                .replace(NATIONAL_IDENTITY_NUMBER, who.nationalIdentityNumber)
    }

    static Map expand(Map body, Persona.Identity who) {
        body.collectEntries { key, value -> [key, value instanceof String ? expand(value, who) : value] }
    }

    /** What {@link #reduce} took out of a body, for the facts of the exchange. */
    static class Reduced {
        String body
        X509Certificate certificate
        byte[] signature
        /** {@code cert} and {@code signature.value} where the raw text spelled the value with escapes: the placeholder hides that. */
        List<String> escaped = []
    }

    /**
     * The raw text of an answer with every placeholder in place. Each value is found by reading the text
     * as JSON, and the text of that one value, quotation marks included, is replaced where it stands:
     * the bytes around it are never rewritten. Then the user's numbers are replaced wherever they stand,
     * also in the two malformed forms a request can carry them in. A body that is not a JSON object
     * only loses the user's numbers.
     */
    static Reduced reduce(String body, Persona.Identity who) {
        def reduced = new Reduced(body: body)
        // From the last value to the first, so that the places of the ones before it hold.
        (strings(body) ?: []).sort { -it.start }.each { Map found ->
            String value = found.value
            String placeholder = null
            if (found.member == "cert") {
                reduced.certificate = certificate(value)
                placeholder = reduced.certificate == null ? NOT_A_CERTIFICATE : CERTIFICATE
            } else if (found.member == "signature.value") {
                reduced.signature = base64(value)
                placeholder = reduced.signature == null ? NOT_A_SIGNATURE : SIGNATURE
            } else if (value ==~ BY_MEMBER[found.member][1] && found.plain) {
                placeholder = BY_MEMBER[found.member][0]
            }
            if (placeholder != null) {
                if (!found.plain) {
                    reduced.escaped << (found.member as String)
                }
                reduced.body = reduced.body.substring(0, found.start as int) + '"' + placeholder + '"' + reduced.body.substring(found.end as int)
            }
        }
        reduced.body = reduced.body.replace(who.phoneNumber, PHONE_NUMBER).replace(who.nationalIdentityNumber, NATIONAL_IDENTITY_NUMBER)
                .replace(who.phoneNumber.substring(1), PHONE_NUMBER_WITHOUT_PLUS)
                .replace(who.nationalIdentityNumber.substring(0, 10), NATIONAL_IDENTITY_NUMBER_TEN_DIGITS)
        reduced
    }

    /**
     * The string values a placeholder can stand for, each with the place of its text in the body (from
     * its opening quotation mark to after its closing one), its value as read, and whether the text is
     * the value as it is, without escapes. Null for a body that is not one JSON object.
     */
    private static List<Map> strings(String body) {
        List<Map> found = []
        try {
            JSON.createParser(body).withCloseable { parser ->
                if (parser.nextToken() != JsonToken.START_OBJECT) {
                    return null
                }
                for (def token = parser.nextToken(); token != null; token = parser.nextToken()) {
                    if (token != JsonToken.VALUE_STRING) {
                        continue
                    }
                    def context = parser.parsingContext
                    String member = context.parent.inRoot() ? context.currentName
                            : context.parent.inObject() && context.parent.parent.inRoot() ? "${context.parent.currentName}.${context.currentName}"
                            : null
                    if (member != "cert" && member != "signature.value" && !BY_MEMBER.containsKey(member)) {
                        continue
                    }
                    int start = parser.currentTokenLocation().charOffset as int
                    int end = start + 1
                    while (body.charAt(end) != '"' as char) {
                        end += body.charAt(end) == '\\' as char ? 2 : 1
                    }
                    end++
                    String value = parser.text
                    if (body.charAt(start) != '"' as char) {
                        throw new IllegalStateException("the value of ${member} is not where the parser says it is")
                    }
                    found << [member: member, start: start, end: end, value: value, plain: body.substring(start, end) == '"' + value + '"']
                }
                found
            }
        } catch (IOException ignored) {
            null
        }
    }

    /**
     * Response headers with lower-case names, in the order of the names. A date and a cookie are
     * placeholders, and so is the value of every header that is not in {@link #HEADERS_KEPT}.
     */
    static Map<String, List<String>> reduceHeaders(Map<String, List<String>> headers) {
        new TreeMap<String, List<String>>(headers.collectEntries { name, values ->
            String lower = name.toLowerCase(Locale.ROOT)
            [lower, values.collect { value ->
                lower == "set-cookie" ? COOKIE : lower == "date" && isHttpDate(value) ? HTTP_DATE : lower in HEADERS_KEPT ? value : HEADER_VALUE
            }]
        } as Map<String, List<String>>)
    }

    /** The JSON object a body is, or null. */
    static JsonNode object(String body) {
        try {
            def json = JSON.readTree(body)
            json != null && json.object ? json : null
        } catch (IOException ignored) {
            null
        }
    }

    private static X509Certificate certificate(String value) {
        byte[] der = base64(value)
        try {
            der == null ? null : CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(der)) as X509Certificate
        } catch (CertificateException ignored) {
            null
        }
    }

    private static byte[] base64(String value) {
        try {
            byte[] bytes = Base64.decoder.decode(value)
            bytes.length > 0 && Base64.encoder.encodeToString(bytes) == value ? bytes : null
        } catch (IllegalArgumentException ignored) {
            null
        }
    }

    private static boolean isHttpDate(String value) {
        try {
            DateTimeFormatter.RFC_1123_DATE_TIME.parse(value)
            true
        } catch (DateTimeParseException ignored) {
            false
        }
    }
}
