package ee.testgov.mobileidmock.demo

import org.opentest4j.TestAbortedException
import spock.lang.Requires
import spock.lang.Specification

import java.nio.file.Files
import java.nio.file.Path
import java.time.LocalDate

/**
 * The probe of SK's DEMO service, run only by {@code ./gradlew demoSync}: the {@code test} task leaves
 * this class out by name (see build.gradle.kts), and outside Gradle it is skipped without {@code demo.mode}.
 * {@code check} sends the cases, with SK's test numbers, and fails when an answer differs from its
 * fixture ({@link Comparison}) or a signature does not verify: the service has drifted from what the
 * mock was built against. {@code harvest} rewrites the fixtures from the answers: raw bodies and headers,
 * reduced to placeholders and facts, so that no test number, certificate or signature is written; the
 * reduced answers are checked for that before any file is touched ({@link Fixtures#writeAll}).
 * Requests go out one at a time, half a second apart, and never more than the budget below; a service
 * that does not answer, or is not reached, aborts the run without a verdict ({@link CaseRunner.Unavailable}).
 * Every run leaves a report for a person and a result for a program under {@code build/reports}
 * ({@link SyncOutcome}), also a run that throws: its result is {@code broken}. On a CI machine it runs
 * only for the scheduled workflow ({@link DemoGuard}).
 */
@Requires({ System.getProperty("demo.mode") })
class DemoSyncSpec extends Specification {

    static final String DEMO = "https://tsp.demo.sk.ee/mid-api"
    /** No run sends more than this, whatever the case list grows to. */
    static final int HARD_BUDGET = 130
    static final Path VERSION_RESOURCE = Path.of("src", "main", "resources", "demo-version.txt")
    static final Path REPORTS = Path.of("build", "reports")

    def "DEMO answers as the fixtures say"() {
        given:
        DemoGuard.check(System.getenv())
        boolean harvest = System.getProperty("demo.mode") == "harvest"
        boolean full = harvest || System.getProperty("demo.scope") == "full"
        String only = System.getProperty("demo.case")
        def cases = DemoCase.all().findAll { only ? it.name == only || it.name == "version" : full || it.core }
        // The version line goes first: CaseRunner judges by the first answer whether the service was reached.
        assert cases.first().name == "version"
        int budget = cases.sum { it.maxRequests() } as int
        assert budget <= HARD_BUDGET
        def runner = new CaseRunner(DEMO, budget, 500)
        String scope = SyncOutcome.scope(harvest, System.getProperty("demo.scope"), only)
        def report = ["demoSync ${harvest ? 'harvest' : 'check'} (${full ? 'full' : 'core'}), ${cases.size()} cases, at most ${budget} requests".toString()]

        when:
        List<String> drift = SyncOutcome.guarded(REPORTS, harvest, scope, report, { runner.used }) {
            probe(cases, runner, harvest, scope, report)
        }

        then:
        drift.empty
    }

    /** Sends the cases, compares or harvests, writes the outcome, and returns what differs. */
    private static List<String> probe(List<DemoCase> cases, CaseRunner runner, boolean harvest, String scope, List<String> report) {
        Map<String, List<Map>> answers = [:]
        try {
            cases.each { answers[it.name] = runner.run(it, it.persona.onDemo) }
        } catch (CaseRunner.Unavailable e) {
            report << "DEMO unavailable after ${runner.used} requests: ${e.message}".toString()
            write(SyncOutcome.NO_VERDICT, harvest, scope, runner.used, null, [], report)
            throw new TestAbortedException("DEMO unavailable, no verdict: ${e.message}")
        }
        String version = (answers.version[0].response.body as String).strip()
        report << "${runner.used} requests sent; DEMO is ${version}".toString()

        List<String> drift = []
        List<String> driftedCases = []
        if (harvest) {
            try {
                Fixtures.writeAll(answers, LocalDate.now().toString(), version, runner.persons)
            } catch (Hygiene.Refused e) {
                report << "HARVEST REFUSED: ${e.message}".toString()
                write(SyncOutcome.REFUSED, harvest, scope, runner.used, version, [], report)
                throw e
            }
            Files.writeString(VERSION_RESOURCE, version + "\n")
            report << "fixtures rewritten under ${Fixtures.DIRECTORY}".toString()
        } else {
            String harvestedVersion = Files.readString(VERSION_RESOURCE).strip()
            if (version != harvestedVersion) {
                report << "note: the fixtures were harvested from ${harvestedVersion}".toString()
            }
            cases.findAll { !it.measurement }.each { demoCase ->
                if (!Fixtures.exists(demoCase.name)) {
                    drift << "${demoCase.name}: no fixture, harvest it".toString()
                    driftedCases << demoCase.name
                    return
                }
                def differences = Comparison.differences(Fixtures.read(demoCase.name), answers[demoCase.name], true)
                if (differences) {
                    drift << "${demoCase.name}:\n    ${differences.join('\n    ')}".toString()
                    driftedCases << demoCase.name
                }
            }
        }
        cases.findAll { it.signed }.each {
            if (answers[it.name].last().facts?.signature?.scheme == Crypto.NONE) {
                drift << "${it.name}: the signature does not verify against the certificate".toString()
                driftedCases << it.name
            }
        }
        report.addAll(drift.empty ? ["no drift"] : ["DRIFT in ${drift.size()} cases:".toString()] + drift)
        write(harvest && drift.empty ? SyncOutcome.HARVESTED : SyncOutcome.ofCheck(driftedCases), harvest, scope,
                runner.used, version, driftedCases.unique(), report)
        drift
    }

    private static void write(String outcome, boolean harvest, String scope, int requests, String version,
                              Collection<String> driftedCases, List<String> report) {
        SyncOutcome.write(REPORTS, outcome, harvest, scope, requests, version, driftedCases, report)
        println report.join("\n")
    }
}
