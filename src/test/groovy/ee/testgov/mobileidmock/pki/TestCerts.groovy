package ee.testgov.mobileidmock.pki

import ee.testgov.mobileidmock.demo.CertificateProfile
import ee.testgov.mobileidmock.demo.Template
import org.bouncycastle.asn1.ASN1Encodable
import org.bouncycastle.asn1.ASN1ObjectIdentifier
import org.bouncycastle.asn1.ASN1OctetString
import org.bouncycastle.asn1.ASN1Primitive
import org.bouncycastle.asn1.ASN1Sequence
import org.bouncycastle.asn1.ASN1TaggedObject
import org.bouncycastle.asn1.DERIA5String
import org.bouncycastle.asn1.DEROctetString
import org.bouncycastle.asn1.DERPrintableString
import org.bouncycastle.asn1.DERSequence
import org.bouncycastle.asn1.DERTaggedObject
import org.bouncycastle.asn1.DERUTF8String
import org.bouncycastle.asn1.x500.AttributeTypeAndValue
import org.bouncycastle.asn1.x500.RDN
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x500.X500NameBuilder
import org.bouncycastle.asn1.x500.style.BCStyle
import org.bouncycastle.asn1.x509.BasicConstraints
import org.bouncycastle.asn1.x509.Extension
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder

import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.Certificate
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.security.spec.RSAKeyGenParameterSpec
import java.time.Instant
import java.time.temporal.ChronoUnit

/**
 * Test helper that mints leaves: a plain self-signed one for tests that only need a key, and one built
 * after a {@link CertificateProfile} of a fixture, issued by a CA made for the purpose.
 */
class TestCerts {

    /** A CA of the tests: its certificate is what a relying party of the tests trusts. */
    static class Issuer {
        X500Name name
        KeyPair keyPair
        X509Certificate certificate
    }

    private static final Map<String, String> CURVES = ["OID 1.2.840.10045.3.1.7": "secp256r1", "OID 1.3.132.0.34": "secp384r1"]

    static CertAndKey selfSigned(String country, String code, PersonName name, String keyAlgorithm = "EC") {
        def keyPair = keyAlgorithm == "EC" ? ecKeyPair("secp256r1") : rsaKeyPair(2048, RSAKeyGenParameterSpec.F4)
        def subject = new X500NameBuilder(BCStyle.INSTANCE)
                .addRDN(BCStyle.C, country)
                .addRDN(BCStyle.CN, "${name.givenName()},${name.surname()}")
                .addRDN(BCStyle.SURNAME, name.surname())
                .addRDN(BCStyle.GIVENNAME, name.givenName())
                .addRDN(BCStyle.SERIALNUMBER, "PNO${country}-${code}")
                .build()
        def from = Date.from(Instant.now().minus(1, ChronoUnit.DAYS))
        def to = Date.from(Instant.now().plus(365, ChronoUnit.DAYS))
        def builder = new JcaX509v3CertificateBuilder(subject, new BigInteger(64, new SecureRandom()), from, to, subject, keyPair.public)
        def signer = new JcaContentSignerBuilder(keyAlgorithm == "EC" ? "SHA256withECDSA" : "SHA256withRSA").build(keyPair.private)
        new CertAndKey(new JcaX509CertificateConverter().getCertificate(builder.build(signer)), keyPair.private)
    }

    /**
     * A CA for leaves of the profile: its name has the attribute types and string types of the profile's
     * issuer with values of its own, and its key is of the kind the profile's signature algorithm needs.
     */
    static Issuer issuerFor(Map profile) {
        def name = name(profile.issuer as List<Map>) { Map attribute ->
            attribute.name == "C" ? attribute.value as String : "mobile-id-mock tests ${attribute.name}".toString()
        }
        String algorithm = profile.signatureAlgorithm.name
        def keyPair = algorithm.endsWith("ECDSA") ? ecKeyPair("secp384r1") : rsaKeyPair(2048, RSAKeyGenParameterSpec.F4)
        def from = Date.from(Instant.now().minus(2, ChronoUnit.DAYS))
        def to = Date.from(Instant.now().plus(3650, ChronoUnit.DAYS))
        def builder = new JcaX509v3CertificateBuilder(name, new BigInteger(64, new SecureRandom()), from, to, name, keyPair.public)
        builder.addExtension(Extension.basicConstraints, true, new BasicConstraints(true))
        def certificate = new JcaX509CertificateConverter().getCertificate(builder.build(new JcaContentSignerBuilder(algorithm).build(keyPair.private)))
        new Issuer(name: name, keyPair: keyPair, certificate: certificate)
    }

    /**
     * A leaf with the profile, for the given person: the subject's attributes, the key, the signature
     * algorithm, the length of validity and the extensions are the profile's. What a profile leaves to
     * the issuing CA is the tests' own: the issuer's name, the key identifiers, and the addresses in the
     * authority information access and the CRL distribution points, which lead nowhere.
     */
    static CertAndKey fromProfile(Map profile, Issuer issuer, String country, String code, PersonName person) {
        Map key = profile.publicKey as Map
        def keyPair = key.algorithm == "RSA" ? rsaKeyPair(key.bits as int, key.publicExponent as BigInteger) : ecKeyPair(CURVES[key.curve as String])
        def subject = name(profile.subject as List<Map>) { Map attribute ->
            (attribute.value as String)
                    .replace(CertificateProfile.COUNTRY, country)
                    .replace(CertificateProfile.GIVEN_NAME, person.givenName())
                    .replace(CertificateProfile.SURNAME, person.surname())
                    .replace(Template.NATIONAL_IDENTITY_NUMBER, code)
                    .replaceAll(/\{(\d+) digits\}/) { String all, String count -> "0" * (count as int) }
        }
        byte[] serial = new byte[profile.serialNumberBytes as int]
        new SecureRandom().nextBytes(serial)
        serial[0] = ((serial[0] & 0x3f) | 0x40) as byte  // positive, and as long as the profile says
        def from = Instant.now().minus(1, ChronoUnit.DAYS).truncatedTo(ChronoUnit.SECONDS)
        def to = from.plusSeconds(profile.validity.seconds as long)
        def builder = new JcaX509v3CertificateBuilder(issuer.name, new BigInteger(serial), Date.from(from), Date.from(to), subject, keyPair.public)
        (profile.extensions as List<Map>).each { Map extension ->
            builder.addExtension(new ASN1ObjectIdentifier(extension.oid as String), extension.critical as boolean, extensionValue(extension, issuer, keyPair))
        }
        def signer = new JcaContentSignerBuilder(profile.signatureAlgorithm.name as String).build(issuer.keyPair.private)
        new CertAndKey(new JcaX509CertificateConverter().getCertificate(builder.build(signer)), keyPair.private)
    }

    static byte[] toPkcs12(CertAndKey certAndKey, String password) {
        def keyStore = KeyStore.getInstance("PKCS12")
        keyStore.load(null, null)
        keyStore.setKeyEntry("leaf", certAndKey.privateKey(), password.toCharArray(),
                [certAndKey.certificate()] as Certificate[])
        def out = new ByteArrayOutputStream()
        keyStore.store(out, password.toCharArray())
        out.toByteArray()
    }

    private static ASN1Encodable extensionValue(Map extension, Issuer issuer, KeyPair keyPair) {
        switch (extension.name) {
            case "subjectKeyIdentifier": return new DEROctetString(sha1(keyPair.public.encoded))
            case "authorityKeyIdentifier": return new DERSequence(new DERTaggedObject(false, 0, new DEROctetString(sha1(issuer.keyPair.public.encoded))))
            case "authorityInfoAccess":
            case "cRLDistributionPoints": return withAddressesThatLeadNowhere(ASN1Primitive.fromByteArray((extension.der as String).decodeHex()))
            default: return ASN1Primitive.fromByteArray((extension.der as String).decodeHex())
        }
    }

    /** The same structure with every address (a general name of type [6]) replaced: the tests call no CA. */
    private static ASN1Primitive withAddressesThatLeadNowhere(ASN1Primitive value) {
        if (value instanceof ASN1Sequence) {
            return new DERSequence(value.collect { withAddressesThatLeadNowhere((it as ASN1Encodable).toASN1Primitive()) } as ASN1Encodable[])
        }
        if (value instanceof ASN1TaggedObject) {
            def base = value.baseObject.toASN1Primitive()
            if (value.tagNo == 6 && base instanceof ASN1OctetString) {
                return new DERTaggedObject(false, 6, new DERIA5String("http://mobile-id-mock.invalid/"))
            }
            return new DERTaggedObject(value.explicit, value.tagNo, withAddressesThatLeadNowhere(base))
        }
        value
    }

    private static X500Name name(List<Map> attributes, Closure<String> valueOf) {
        new X500Name(attributes.collect { Map attribute ->
            String value = valueOf(attribute)
            def encoded = attribute.encoding == "PrintableString" ? new DERPrintableString(value) : new DERUTF8String(value)
            if (!(attribute.encoding in ["PrintableString", "UTF8String"])) {
                throw new IllegalStateException("no ${attribute.encoding} in a test certificate yet")
            }
            new RDN(new AttributeTypeAndValue(new ASN1ObjectIdentifier(attribute.type as String), encoded))
        } as RDN[])
    }

    private static KeyPair ecKeyPair(String curve) {
        def generator = KeyPairGenerator.getInstance("EC")
        generator.initialize(new ECGenParameterSpec(curve))
        generator.generateKeyPair()
    }

    private static KeyPair rsaKeyPair(int bits, BigInteger publicExponent) {
        def generator = KeyPairGenerator.getInstance("RSA")
        generator.initialize(new RSAKeyGenParameterSpec(bits, publicExponent))
        generator.generateKeyPair()
    }

    private static byte[] sha1(byte[] bytes) { MessageDigest.getInstance("SHA-1").digest(bytes) }
}
