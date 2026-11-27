package ee.testgov.mobileidmock.signature

import ee.testgov.mobileidmock.outcome.TestAccounts
import ee.testgov.mobileidmock.pki.PersonName
import ee.testgov.mobileidmock.pki.TestCerts
import spock.lang.Specification

import java.security.MessageDigest
import java.security.Signature

class SignerSpec extends Specification {

    static final PersonName NAME = new PersonName(TestAccounts.GIVEN_NAME, TestAccounts.SURNAME)

    def "an EC P-256 key signs the #hashType hash itself; the value is r || s, 64 bytes"() {
        given:
        def leaf = TestCerts.selfSigned("EE", "30001010015", NAME, "EC")
        byte[] hash = MessageDigest.getInstance(jcaName).digest("data".bytes)

        when:
        def result = new Signer().sign(leaf.privateKey(), hash, hashType)
        byte[] value = Base64.decoder.decode(result.value())

        then:
        result.algorithm() == "${hashType}WithECEncryption"
        value.length == 64

        and: "a standard ECDSA verification over the data (which hashes it once) accepts it"
        def verifier = Signature.getInstance("${jcaName.replace('-', '')}withECDSAinP1363Format")
        verifier.initVerify(leaf.certificate().publicKey)
        verifier.update("data".bytes)
        verifier.verify(value)

        where:
        hashType        | jcaName
        HashType.SHA256 | "SHA-256"
        HashType.SHA384 | "SHA-384"
        HashType.SHA512 | "SHA-512"
    }

    def "an RSA key signs the DigestInfo of the #hashType hash with PKCS#1 v1.5"() {
        given:
        def leaf = TestCerts.selfSigned("EE", "30001010015", NAME, "RSA")
        byte[] hash = MessageDigest.getInstance(jcaName).digest("data".bytes)

        when:
        def result = new Signer().sign(leaf.privateKey(), hash, hashType)

        then:
        result.algorithm() == "${hashType}WithRSAEncryption"

        and: "a standard RSA verification over the data accepts it"
        def verifier = Signature.getInstance("${jcaName.replace('-', '')}withRSA")
        verifier.initVerify(leaf.certificate().publicKey)
        verifier.update("data".bytes)
        verifier.verify(Base64.decoder.decode(result.value()))

        where:
        hashType        | jcaName
        HashType.SHA256 | "SHA-256"
        HashType.SHA384 | "SHA-384"
        HashType.SHA512 | "SHA-512"
    }
}
