package ee.testgov.mobileidmock.pki;

import java.util.Locale;

/** A Mobile-ID leaf kind in the test PKI: an authentication leaf or a signing leaf. */
public enum LeafType {
    AUTH,
    SIGN;

    /** Path segment used by the PKI management API ({@code auth} / {@code sign}). */
    public String path() {
        return name().toLowerCase(Locale.ROOT);
    }
}
