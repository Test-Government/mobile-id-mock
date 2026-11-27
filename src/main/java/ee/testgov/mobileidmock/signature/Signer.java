package ee.testgov.mobileidmock.signature;

import ee.testgov.mobileidmock.dto.SessionSignature;

import java.security.GeneralSecurityException;
import java.security.PrivateKey;
import java.security.Signature;
import java.util.Base64;

/**
 * Signs the submitted hash as a Mobile-ID SIM does, in the encoding SK's client verifies: for an EC key
 * the raw hash with ECDSA, the value being the concatenation {@code r || s} (not a DER sequence); for an
 * RSA key PKCS#1 v1.5 over the DigestInfo of the hash. The hash is never hashed again.
 */
public final class Signer {

    public SessionSignature sign(PrivateKey privateKey, byte[] hash, HashType hashType) {
        return switch (privateKey.getAlgorithm()) {
            case "EC" -> new SessionSignature(hashType.name() + "WithECEncryption",
                    sign("NONEwithECDSAinP1363Format", privateKey, hash));
            case "RSA" -> new SessionSignature(hashType.name() + "WithRSAEncryption",
                    sign("NONEwithRSA", privateKey, hashType.digestInfo(hash)));
            default -> throw new IllegalStateException("Unsupported key algorithm " + privateKey.getAlgorithm());
        };
    }

    private static String sign(String algorithm, PrivateKey privateKey, byte[] input) {
        try {
            Signature signature = Signature.getInstance(algorithm);
            signature.initSign(privateKey);
            signature.update(input);
            return Base64.getEncoder().encodeToString(signature.sign());
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("Failed to produce " + algorithm + " signature", e);
        }
    }
}
