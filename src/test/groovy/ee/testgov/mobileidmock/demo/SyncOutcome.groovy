package ee.testgov.mobileidmock.demo

import org.opentest4j.TestAbortedException

import java.nio.file.Files
import java.nio.file.Path

/**
 * What a run of {@link DemoSyncSpec} came to, written for a program to read: the report
 * ({@code demo-sync.txt}) is for a person, this file ({@code demo-sync.json}) for the script that
 * turns a scheduled check into a verdict (scripts/drift-verdict.sh). The task's exit code cannot
 * carry it: Gradle ends a run that was aborted for want of an answer like one that passed.
 *
 * <pre>
 * outcome     match        every compared answer of DEMO is the fixture's
 *             drift        at least one differs, or a signature does not verify
 *             no-verdict   DEMO did not answer, answered 5xx, or something in front of it answered
 *                          the first request: nothing is known
 *             broken       the probe threw: nothing is known about DEMO, and the run is no proof
 *             harvested    the fixtures were rewritten (mode harvest)
 *             refused      the harvest wrote nothing: an answer held what a fixture must not hold
 * mode        check | harvest
 * scope       core | full | case (one case was selected: never a proof of the whole)
 * requests    how many were sent
 * demoVersion DEMO's version line, absent when it did not answer
 * drift       the names of the cases that differ
 * error       for broken: the class of what was thrown and where, never its message (an answer of
 *             DEMO may be quoted in one)
 * </pre>
 */
class SyncOutcome {

    static final String MATCH = "match"
    static final String DRIFT = "drift"
    static final String NO_VERDICT = "no-verdict"
    static final String HARVESTED = "harvested"
    static final String REFUSED = "refused"
    static final String BROKEN = "broken"

    static final String REPORT = "demo-sync.txt"
    static final String RESULT = "demo-sync.json"

    /** The outcome of a comparison: the names of the differing cases decide. */
    static String ofCheck(Collection<String> driftedCases) {
        driftedCases.empty ? MATCH : DRIFT
    }

    /** {@code full} for a harvest, which always sends every case; {@code case} when one was picked. */
    static String scope(boolean harvest, String scopeProperty, String onlyCase) {
        onlyCase ? "case" : harvest || scopeProperty == "full" ? "full" : "core"
    }

    /** Writes both files into {@code directory}, replacing what a run before left there. */
    static void write(Path directory, String outcome, boolean harvest, String scope, int requests, String demoVersion,
                      Collection<String> driftedCases, List<String> report, String error = null) {
        Files.createDirectories(directory)
        Files.writeString(directory.resolve(REPORT), report.join("\n") + "\n")
        Map result = [outcome: outcome, mode: harvest ? "harvest" : "check", scope: scope, requests: requests]
        if (demoVersion != null) {
            result.demoVersion = demoVersion
        }
        result.drift = driftedCases.toList()
        if (error != null) {
            result.error = error
        }
        Files.writeString(directory.resolve(RESULT), Template.JSON.writeValueAsString(result) + "\n")
    }

    /**
     * Runs the probe and makes sure it leaves a result whatever happens. A probe that ends by itself
     * writes its own; one that throws anything else gets {@code broken} written for it here, and the
     * exception goes on. Without this an exception would leave no file at all, or the file of an
     * earlier run, and a program could not tell a probe that broke from one that never ran.
     *
     * @param requests how many requests were sent so far
     */
    static <T> T guarded(Path directory, boolean harvest, String scope, List<String> report,
                         Closure<Integer> requests, Closure<T> probe) {
        try {
            return probe()
        } catch (TestAbortedException | Hygiene.Refused e) {
            // No verdict, or a refused harvest: the probe wrote that outcome before it threw.
            throw e
        } catch (Throwable e) {
            String where = e.stackTrace.find { it.className.startsWith(SyncOutcome.package.name) }
            String error = "${e.class.name}${where ? ' at ' + where : ''}".toString()
            write(directory, BROKEN, harvest, scope, requests(), null, [],
                    report + ["THE PROBE BROKE after ${requests()} requests: ${error}".toString()], error)
            throw e
        }
    }
}
