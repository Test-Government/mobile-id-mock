package ee.testgov.mobileidmock.demo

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
 *             no-verdict   DEMO did not answer, or answered 5xx: nothing is known
 *             harvested    the fixtures were rewritten (mode harvest)
 *             refused      the harvest wrote nothing: an answer held what a fixture must not hold
 * mode        check | harvest
 * scope       core | full | case (one case was selected: never a proof of the whole)
 * requests    how many were sent
 * demoVersion DEMO's version line, absent when it did not answer
 * drift       the names of the cases that differ
 * </pre>
 */
class SyncOutcome {

    static final String MATCH = "match"
    static final String DRIFT = "drift"
    static final String NO_VERDICT = "no-verdict"
    static final String HARVESTED = "harvested"
    static final String REFUSED = "refused"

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
                      Collection<String> driftedCases, List<String> report) {
        Files.createDirectories(directory)
        Files.writeString(directory.resolve(REPORT), report.join("\n") + "\n")
        Map result = [outcome: outcome, mode: harvest ? "harvest" : "check", scope: scope, requests: requests]
        if (demoVersion != null) {
            result.demoVersion = demoVersion
        }
        result.drift = driftedCases.toList()
        Files.writeString(directory.resolve(RESULT), Template.JSON.writeValueAsString(result) + "\n")
    }
}
