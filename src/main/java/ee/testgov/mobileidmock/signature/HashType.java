package ee.testgov.mobileidmock.signature;

import java.util.Optional;

/** The hash algorithms MID REST accepts, by their API identifiers, with the DER DigestInfo prefix RSA signing needs. */
public enum HashType {
    SHA256(32, new byte[]{0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, (byte) 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20}),
    SHA384(48, new byte[]{0x30, 0x41, 0x30, 0x0d, 0x06, 0x09, 0x60, (byte) 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02, 0x05, 0x00, 0x04, 0x30}),
    SHA512(64, new byte[]{0x30, 0x51, 0x30, 0x0d, 0x06, 0x09, 0x60, (byte) 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x03, 0x05, 0x00, 0x04, 0x40});

    private final int lengthInBytes;
    private final byte[] digestInfoPrefix;

    HashType(int lengthInBytes, byte[] digestInfoPrefix) {
        this.lengthInBytes = lengthInBytes;
        this.digestInfoPrefix = digestInfoPrefix;
    }

    public int lengthInBytes() {
        return lengthInBytes;
    }

    byte[] digestInfo(byte[] hash) {
        byte[] digestInfo = new byte[digestInfoPrefix.length + hash.length];
        System.arraycopy(digestInfoPrefix, 0, digestInfo, 0, digestInfoPrefix.length);
        System.arraycopy(hash, 0, digestInfo, digestInfoPrefix.length, hash.length);
        return digestInfo;
    }

    public static Optional<HashType> fromApi(String name) {
        for (HashType type : values()) {
            if (type.name().equals(name)) {
                return Optional.of(type);
            }
        }
        return Optional.empty();
    }
}
