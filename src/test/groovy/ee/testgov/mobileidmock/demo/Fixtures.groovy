package ee.testgov.mobileidmock.demo

import com.fasterxml.jackson.core.util.DefaultIndenter
import com.fasterxml.jackson.core.util.DefaultPrettyPrinter

import java.nio.file.Files
import java.nio.file.Path

/**
 * The answers of SK's DEMO, one file per case under {@code src/test/resources/demo}: what was asked (in
 * placeholders), what came back (reduced to placeholders and facts, see {@link Template}), and when.
 * They hold answers, not users. A fixture says in {@code form} what its answers are:
 * <ul>
 *   <li>{@link #RAW}: written by the harvest. A body is the text of the bytes DEMO sent and the headers
 *       are kept; the comparison is byte for byte.</li>
 *   <li>{@link #PARSED}: converted from answers kept as parsed JSON. A JSON body is the tree that was
 *       read (members in their order, null as null), so whitespace and escaping are unknown, and there
 *       are no headers. A harvest replaces such a fixture with a raw one.</li>
 * </ul>
 */
class Fixtures {

    static final String RAW = "raw"
    static final String PARSED = "parsed"

    static final Path DIRECTORY = Path.of("src", "test", "resources", "demo")

    private static final DefaultPrettyPrinter PRINTER = new DefaultPrettyPrinter().with {
        def indenter = new DefaultIndenter("    ", "\n")
        it.indentObjectsWith(indenter)
        it.indentArraysWith(indenter)
        it
    }

    /** The text of a fixture file. */
    static String render(String name, String form, List<Map> exchanges, String harvested, String demoVersion) {
        def content = [case: name, form: form, harvested: harvested, demoVersion: demoVersion, exchanges: exchanges]
        Template.JSON.writer(PRINTER).writeValueAsString(content) + "\n"
    }

    /**
     * Writes a harvest: one raw fixture per case, all of them or none. Every text is checked first
     * ({@link Hygiene#violations}); if one of them holds what a fixture must not hold, no file is
     * touched and {@link Hygiene.Refused} says which cases and which rules, never which values.
     *
     * @param answers the reduced exchanges by case name
     * @param persons names from the certificates of the run ({@link CaseRunner#persons})
     */
    static void writeAll(Map<String, List<Map>> answers, String harvested, String demoVersion, Collection<String> persons, Path directory = DIRECTORY) {
        Map<String, String> texts = answers.collectEntries { name, exchanges -> [name, render(name, RAW, exchanges, harvested, demoVersion)] }
        List<String> refused = texts.collectMany { name, text -> Hygiene.violations(text, persons).collect { "${name}: ${it}".toString() } }
        if (refused) {
            throw new Hygiene.Refused("nothing was written, the reduced answers still hold:\n    " + refused.join("\n    "))
        }
        Files.createDirectories(directory)
        texts.each { name, text -> Files.writeString(directory.resolve("${name}.json"), text) }
    }

    static boolean exists(String name) { Files.exists(file(name)) }

    /** The fixture as it is written: objects as maps in the order of their members. */
    static Map read(String name, Path directory = DIRECTORY) {
        Template.JSON.readValue(directory.resolve("${name}.json").toFile(), LinkedHashMap)
    }

    /** The profile of the first certificate a fixture's answers carry. */
    static Map certificateProfile(String name) {
        read(name).exchanges.findResult { it.facts?.certificate } as Map
    }

    private static Path file(String name) { DIRECTORY.resolve("${name}.json") }
}
