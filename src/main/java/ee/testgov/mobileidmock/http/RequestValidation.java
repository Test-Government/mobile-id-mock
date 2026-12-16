package ee.testgov.mobileidmock.http;

import ee.testgov.mobileidmock.dto.CertificateRequest;
import ee.testgov.mobileidmock.dto.SessionRequest;
import ee.testgov.mobileidmock.signature.HashType;

import java.util.Base64;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Checks of the request bodies; a failed one raises {@link BadRequestException}, mapped to HTTP 400
 * with the message as {@code error}. Every message is the DEMO service's own, harvested with one fault
 * per request (fixtures {@code error-*}). Which fault the service reports when a request has several is
 * not fixed there; the mock checks in the order of this class.
 */
public final class RequestValidation {

    private static final Pattern PHONE_NUMBER = Pattern.compile("\\+\\d{8,30}");
    private static final Pattern NATIONAL_IDENTITY_NUMBER = Pattern.compile("\\d{11}");
    private static final Set<String> LANGUAGES = Set.of("EST", "ENG", "RUS", "LIT");
    private static final String GSM_7 = "GSM-7";
    private static final String UCS_2 = "UCS-2";
    private static final String HASH_FORM = "hash must be valid Base64 string with length between 44 and 88";
    /** The characters of the GSM 7-bit alphabet that take two septets: its extension table (3GPP TS 23.038, 6.2.1.1). */
    private static final String GSM_7_TWO_SEPTETS = "\f^{}\\[~]|\u20ac";

    private RequestValidation() {
    }

    public static void certificate(CertificateRequest request) {
        user(request.relyingPartyUUID(), request.relyingPartyName(), request.phoneNumber(), request.nationalIdentityNumber());
    }

    /** Checks everything but the hash value and returns the hash type. */
    public static HashType session(SessionRequest request) {
        user(request.relyingPartyUUID(), request.relyingPartyName(), request.phoneNumber(), request.nationalIdentityNumber());
        required("hash", request.hash());
        if (request.hashType() == null) {
            throw new BadRequestException("hashType allowed values are: SHA256, SHA384 or SHA512");
        }
        HashType hashType = HashType.fromApi(request.hashType())
                .orElseThrow(() -> new BadRequestException("Unknown hashType '" + request.hashType() + "'"));
        if (request.language() == null) {
            throw new BadRequestException("language allowed values are: EST, ENG, LIT or RUS");
        }
        if (!LANGUAGES.contains(request.language())) {
            throw new BadRequestException("Unknown language '" + request.language() + "'");
        }
        displayText(request.displayText(), request.displayTextFormat());
        return hashType;
    }

    /** Decodes the Base64 hash (44 to 88 characters: 32 to 64 bytes) and checks its length against the hash type. */
    public static byte[] hash(String hashInBase64, HashType hashType) {
        byte[] hash;
        try {
            if (hashInBase64.length() < 44 || hashInBase64.length() > 88) {
                throw new BadRequestException(HASH_FORM);
            }
            hash = Base64.getDecoder().decode(hashInBase64);
        } catch (IllegalArgumentException e) {
            throw new BadRequestException(HASH_FORM);
        }
        if (hash.length != hashType.lengthInBytes()) {
            throw new BadRequestException("The length of the hash must match the type of hash");
        }
        return hash;
    }

    private static void user(String relyingPartyUuid, String relyingPartyName, String phoneNumber, String nationalIdentityNumber) {
        // DEMO does not always report the same one of several absent members: an empty request has
        // been answered with the identity number and with the name (fixture error-certificate-empty-body
        // holds the name). The mock reports the name first; the order of the rest is its own.
        required("relyingPartyName", relyingPartyName);
        required("nationalIdentityNumber", nationalIdentityNumber);
        required("phoneNumber", phoneNumber);
        required("relyingPartyUUID", relyingPartyUuid);
        pair(phoneNumber, nationalIdentityNumber);
    }

    /**
     * The form of the pair an account is, as {@link #certificate} and {@link #session} check it and with
     * the same messages: a pair they refuse cannot be an account.
     */
    public static void pair(String phoneNumber, String nationalIdentityNumber) {
        if (!PHONE_NUMBER.matcher(phoneNumber).matches()) {
            throw new BadRequestException("phoneNumber must contain of + and numbers(8-30)");
        }
        if (!NATIONAL_IDENTITY_NUMBER.matcher(nationalIdentityNumber).matches()) {
            throw new BadRequestException("nationalIdentityNumber must contain of 11 digits");
        }
    }

    /**
     * At most 100 GSM-7 characters (the default format) or 50 UCS-2 characters: DEMO's messages say so
     * and no more (fixtures {@code error-signature-display-text-*}). What a character is, is this mock's
     * reading of it: for GSM-7 a septet, so a character of the alphabet's extension table counts twice
     * and any other once, whether or not the alphabet has it; for UCS-2 a 16-bit unit, so a character
     * outside the Basic Multilingual Plane counts twice.
     */
    private static void displayText(String displayText, String displayTextFormat) {
        if (displayTextFormat != null && !GSM_7.equals(displayTextFormat) && !UCS_2.equals(displayTextFormat)) {
            throw new BadRequestException("Unknown displayTextFormat '" + displayTextFormat + "'");
        }
        if (displayText == null) {
            return;
        }
        boolean ucs2 = UCS_2.equals(displayTextFormat);
        int limit = ucs2 ? 50 : 100;
        int length = ucs2 ? displayText.length() : gsm7Septets(displayText);
        if (length > limit) {
            throw new BadRequestException("displayText exceeded maximum allowed length (" + limit + " "
                    + (ucs2 ? UCS_2 : GSM_7) + " characters)");
        }
    }

    private static int gsm7Septets(String text) {
        int septets = 0;
        for (int i = 0; i < text.length(); i++) {
            septets += GSM_7_TWO_SEPTETS.indexOf(text.charAt(i)) >= 0 ? 2 : 1;
        }
        return septets;
    }

    private static void required(String name, String value) {
        if (value == null) {
            throw new BadRequestException(name + " must not be null");
        }
    }
}
