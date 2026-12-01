package ee.testgov.mobileidmock.demo

import org.bouncycastle.asn1.ASN1BitString
import org.bouncycastle.asn1.ASN1Boolean
import org.bouncycastle.asn1.ASN1Encodable
import org.bouncycastle.asn1.ASN1Integer
import org.bouncycastle.asn1.ASN1Null
import org.bouncycastle.asn1.ASN1ObjectIdentifier
import org.bouncycastle.asn1.ASN1OctetString
import org.bouncycastle.asn1.ASN1Primitive
import org.bouncycastle.asn1.ASN1Sequence
import org.bouncycastle.asn1.ASN1Set
import org.bouncycastle.asn1.ASN1String
import org.bouncycastle.asn1.ASN1TaggedObject
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x500.style.BCStyle
import org.bouncycastle.cert.X509CertificateHolder

import java.nio.charset.StandardCharsets
import java.security.cert.X509Certificate
import java.security.interfaces.RSAPublicKey

/**
 * What is kept of a certificate instead of the certificate: its profile. The profile says how the
 * certificate is built (names by attribute type, order and string type; the key's kind; the extensions
 * in their order, with their criticality and with their value where the value says nothing about the
 * person) and leaves out whose it is: the subject's values are placeholders, and the serial number, the
 * key, the key identifiers and the dates are reduced to their size.
 */
class CertificateProfile {

    static final String COUNTRY = "{country}"
    static final String GIVEN_NAME = "{givenName}"
    static final String SURNAME = "{surname}"
    /** In place of what belongs to the issuing CA, when a certificate of another CA is compared. */
    static final String ISSUERS_OWN = "{the issuer's own}"

    private static final String SUBJECT_KEY_IDENTIFIER = "2.5.29.14"
    private static final String AUTHORITY_KEY_IDENTIFIER = "2.5.29.35"
    private static final String AUTHORITY_INFO_ACCESS = "1.3.6.1.5.5.7.1.1"
    private static final String CRL_DISTRIBUTION_POINTS = "2.5.29.31"
    private static final String KEY_USAGE = "2.5.29.15"

    /** Extensions whose value is the same for everyone a CA issues the profile to: kept in full. */
    private static final Map<String, String> IMPERSONAL = [
            "2.5.29.19"            : "basicConstraints",
            (KEY_USAGE)            : "keyUsage",
            "2.5.29.37"            : "extKeyUsage",
            "2.5.29.32"            : "certificatePolicies",
            "1.3.6.1.5.5.7.1.3"    : "qcStatements",
            (AUTHORITY_INFO_ACCESS): "authorityInfoAccess",
            (CRL_DISTRIBUTION_POINTS): "cRLDistributionPoints"]
    /** Extensions that hold a key identifier: their structure is kept, an identifier only as its length. */
    private static final Map<String, String> KEY_IDENTIFIERS = [
            (SUBJECT_KEY_IDENTIFIER)  : "subjectKeyIdentifier",
            (AUTHORITY_KEY_IDENTIFIER): "authorityKeyIdentifier"]

    private static final List<String> KEY_USAGE_BITS = ["digitalSignature", "nonRepudiation", "keyEncipherment", "dataEncipherment",
                                                        "keyAgreement", "keyCertSign", "cRLSign", "encipherOnly", "decipherOnly"]

    /** The profile of a certificate issued to {@code who}. */
    static Map of(X509Certificate certificate, Persona.Identity who) {
        def holder = new X509CertificateHolder(certificate.encoded)
        def structure = holder.toASN1Structure()
        Map person = [(who.nationalIdentityNumber): Template.NATIONAL_IDENTITY_NUMBER,
                      (value(holder.subject, BCStyle.SURNAME))  : SURNAME,
                      (value(holder.subject, BCStyle.GIVENNAME)): GIVEN_NAME].findAll { it.key }
        [version           : holder.versionNumber,
         serialNumberBytes : holder.serialNumber.toByteArray().length,
         signatureAlgorithm: [oid       : holder.signatureAlgorithm.algorithm.id,
                              name      : certificate.sigAlgName,
                              parameters: holder.signatureAlgorithm.parameters == null ? "absent" : describe(holder.signatureAlgorithm.parameters, false)],
         issuer            : attributes(holder.issuer) { type, text -> text },
         validity          : [seconds : (holder.notAfter.time - holder.notBefore.time).intdiv(1000),
                              encoding: [timeType(structure.startDate.toASN1Primitive()), timeType(structure.endDate.toASN1Primitive())]],
         subject           : attributes(holder.subject) { type, text -> subjectValue(type, text, person, who.country) },
         publicKey         : publicKey(certificate, holder),
         extensions        : (holder.extensions?.extensionOIDs ?: []).collect { oid ->
             def extension = holder.extensions.getExtension(oid)
             Map entry = [oid: oid.id, name: IMPERSONAL[oid.id] ?: KEY_IDENTIFIERS[oid.id] ?: "unknown", critical: extension.critical]
             if (IMPERSONAL.containsKey(oid.id)) {
                 entry.der = extension.extnValue.octets.encodeHex().toString()
                 entry.value = oid.id == KEY_USAGE ? keyUsage(extension.parsedValue as ASN1BitString) : describe(extension.parsedValue, false)
             } else if (KEY_IDENTIFIERS.containsKey(oid.id)) {
                 entry.value = describe(extension.parsedValue, true)
             } else {
                 entry.value = "{${extension.extnValue.octets.length} bytes, not kept}".toString()
             }
             entry
         }]
    }

    /** The given name and the surname in the subject of a certificate: what no fixture may hold. */
    static List<String> names(X509Certificate certificate) {
        def subject = new X509CertificateHolder(certificate.encoded).subject
        [value(subject, BCStyle.GIVENNAME), value(subject, BCStyle.SURNAME)].findAll { it }
    }

    /**
     * The profile without what belongs to the CA that issued the certificate: the values of the
     * issuer's name, and the addresses in the authority information access and the CRL distribution
     * points. What is left has to be the same for a certificate of the same kind from any CA.
     */
    static Map withoutIssuersOwn(Map profile) {
        Map copy = Template.JSON.readValue(Template.JSON.writeValueAsString(profile), LinkedHashMap)
        copy.issuer.each { it.value = ISSUERS_OWN }
        copy.extensions.findAll { it.oid in [AUTHORITY_INFO_ACCESS, CRL_DISTRIBUTION_POINTS] }.each {
            it.remove("der")
            it.value = withoutAddresses(it.value)
        }
        copy
    }

    /** The differences between two profiles, member by member; empty when they are the same. */
    static List<String> differences(Map expected, Map actual) {
        (expected.keySet() + actual.keySet()).findAll { canonical(expected[it]) != canonical(actual[it]) }.collect {
            "${it}: expected ${canonical(expected[it])} but was ${canonical(actual[it])}".toString()
        }
    }

    private static String canonical(Object value) { Template.JSON.writeValueAsString(value) }

    private static Object withoutAddresses(Object value) {
        if (value instanceof List) {
            return value.collect { withoutAddresses(it) }
        }
        if (value instanceof Map) {
            return value.collectEntries { key, inner -> [key, key == "[6]" ? ISSUERS_OWN : withoutAddresses(inner)] }
        }
        value
    }

    private static List<Map> attributes(X500Name name, Closure<String> valueOf) {
        name.RDNs.collectMany { rdn ->
            if (rdn.multiValued) {
                throw new IllegalStateException("a name with a multi-valued RDN has no profile yet")
            }
            def attribute = rdn.first
            [[type    : attribute.type.id,
              name    : BCStyle.INSTANCE.oidToDisplayName(attribute.type) ?: "unknown",
              encoding: attribute.value.toASN1Primitive().class.simpleName - "DER" - "ASN1",
              value   : valueOf(attribute.type, attribute.value.toString())]]
        }
    }

    /** A subject value with the person taken out. Digits that are left over are nobody's to keep either. */
    private static String subjectValue(ASN1ObjectIdentifier type, String text, Map<String, String> person, String country) {
        if (type == BCStyle.C && text == country) {
            return COUNTRY
        }
        person.sort { -it.key.length() }.each { value, placeholder -> text = text.replace(value, placeholder) }
        if (type == BCStyle.SERIALNUMBER) {
            text = text.replace("PNO${country}-", "PNO${COUNTRY}-")
        }
        text.replaceAll(/\d{6,}/) { String digits -> "{${digits.length()} digits}" }
    }

    private static String value(X500Name name, ASN1ObjectIdentifier type) {
        def rdns = name.getRDNs(type)
        rdns ? rdns[0].first.value.toString() : null
    }

    private static Map publicKey(X509Certificate certificate, X509CertificateHolder holder) {
        if (certificate.publicKey instanceof RSAPublicKey) {
            def key = certificate.publicKey as RSAPublicKey
            return [algorithm: "RSA", bits: key.modulus.bitLength(), publicExponent: key.publicExponent]
        }
        [algorithm: certificate.publicKey.algorithm, curve: describe(holder.subjectPublicKeyInfo.algorithm.parameters, false)]
    }

    private static List<String> keyUsage(ASN1BitString bits) {
        int value = bits.intValue()  // the first octet is the low byte, and bit 0 of the usage its highest bit
        (0..<KEY_USAGE_BITS.size()).findAll { bit ->
            bit < 8 ? (value & (0x80 >> bit)) != 0 : (value & 0x8000) != 0
        }.collect { KEY_USAGE_BITS[it] }
    }

    private static String timeType(ASN1Primitive time) { time.class.simpleName - "DER" - "ASN1" }

    /**
     * An ASN.1 value as nested lists and strings, in its own order: a sequence is a list, a tagged value a
     * map from its tag. The content of an implicitly tagged primitive is shown as text when it is text
     * (the addresses of a general name), as hexadecimal otherwise. With {@code sizesOnly} an octet string
     * is shown as its length.
     */
    static Object describe(ASN1Encodable encodable, boolean sizesOnly) {
        ASN1Primitive value = encodable.toASN1Primitive()
        switch (value) {
            case ASN1Sequence: return (value as ASN1Sequence).collect { describe(it as ASN1Encodable, sizesOnly) }
            case ASN1Set: return [SET: (value as ASN1Set).collect { describe(it as ASN1Encodable, sizesOnly) }]
            case ASN1ObjectIdentifier: return "OID ${(value as ASN1ObjectIdentifier).id}".toString()
            case ASN1TaggedObject:
                def tagged = value as ASN1TaggedObject
                def base = tagged.baseObject.toASN1Primitive()
                if (base instanceof ASN1OctetString && !sizesOnly) {
                    byte[] content = (base as ASN1OctetString).octets
                    boolean text = content.every { it >= 0x20 && it < 0x7f }
                    return [("[${tagged.tagNo}]".toString()): text ? new String(content, StandardCharsets.US_ASCII) : content.encodeHex().toString()]
                }
                return [("[${tagged.tagNo}]".toString()): describe(base, sizesOnly)]
            case ASN1OctetString:
                byte[] octets = (value as ASN1OctetString).octets
                return sizesOnly ? "OCTET STRING {${octets.length} bytes}".toString() : "OCTET STRING ${octets.encodeHex()}".toString()
            case ASN1BitString: return "BIT STRING ${(value as ASN1BitString).bytes.encodeHex()}, ${(value as ASN1BitString).padBits} unused bits".toString()
            case ASN1Boolean: return "BOOLEAN ${(value as ASN1Boolean).true}".toString()
            case ASN1Integer: return "INTEGER ${(value as ASN1Integer).value}".toString()
            case ASN1Null: return "NULL"
            case ASN1String: return "${value.class.simpleName - 'DER' - 'ASN1'} ${(value as ASN1String).string}".toString()
            default: return "${value.class.simpleName} ${value.encoded.encodeHex()}".toString()
        }
    }
}
