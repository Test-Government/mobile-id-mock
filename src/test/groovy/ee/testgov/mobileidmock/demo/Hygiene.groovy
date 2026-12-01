package ee.testgov.mobileidmock.demo

/**
 * What the text of a fixture must not hold: a user of DEMO, or anything as long as a certificate, a key
 * or a signature. The harvest asks before it writes and writes nothing if the answer is not "nothing"
 * ({@link Fixtures#writeAll}); the build asks about every fixture that is there ({@link DemoFixtureSpec}).
 */
class Hygiene {

    /** A harvest whose reduced answers still hold something they must not: nothing was written. */
    static class Refused extends RuntimeException {
        Refused(String message) { super(message) }
    }

    /**
     * @param persons names read from the certificates of the run, none of which may be in the text
     * @return what was found, by rule and never by value; empty for a text that may be written
     */
    static List<String> violations(String text, Collection<String> persons = []) {
        List<String> found = []
        Persona.values().each { persona ->
            def who = persona.onDemo
            if (text.contains(who.phoneNumber.substring(1)) || text.contains(who.nationalIdentityNumber.substring(0, 10))) {
                found << "a test number of SK, with or without its plus sign or last digit (${persona.name()})".toString()
            }
        }
        // A solidus may be written as an escape in JSON, so it counts with or without its reverse solidus.
        if ((text =~ /(?:[A-Za-z0-9+]|\\{0,2}\/){100,}/).any { String run -> run =~ /[A-Z]/ }) {
            found << "a run of 100 or more Base64 characters: a certificate, a key or a signature"
        }
        if (text.contains("-----BEGIN")) {
            found << "a PEM block"
        }
        if (persons.any { named(text, it) }) {
            found << "a name from the subject of a certificate"
        }
        found
    }

    /**
     * Whether the text holds the name. A name of a few letters is part of many words and may be a word
     * of a fixture itself (a test user's name can be that of a key algorithm), so it counts only where a
     * name can stand: as the whole value of a name's attribute in a certificate profile, or at either end
     * of a string next to a comma, the form of a common name (a string of a body is itself inside a string).
     */
    private static boolean named(String text, String name) {
        if (!name) {
            return false
        }
        name.length() >= 6 ? text.contains(name) : ['"value" : "' + name + '"', '"' + name + ',', ',' + name + '"', ',' + name + '\\"'].any { text.contains(it) }
    }
}
