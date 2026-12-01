package ee.testgov.mobileidmock.demo

/**
 * The probe's own refusal to call SK's DEMO from a CI machine: there it runs only when the scheduled
 * workflow's script says it is the one asking (scripts/demo-drift.sh sets {@code DEMO_SYNC_IN_CI}).
 * A build job, a pull request's job or another workflow that runs {@code ./gradlew demoSync} is
 * refused before a request is made. On a person's own machine nothing is asked: the task is theirs
 * to run.
 *
 * It is a second line behind the script's guards and no more than that: a pull request can change
 * this class or set the variable, and what stops that is the review of the pull request.
 */
class DemoGuard {

    static final String VARIABLE = "DEMO_SYNC_IN_CI"
    static final String SCHEDULED = "demo-drift"

    /** Why the probe must not run in this environment, or null when it may. */
    static String refusal(Map<String, String> environment) {
        boolean ci = environment.CI || environment.GITHUB_ACTIONS
        if (ci && environment[VARIABLE] != SCHEDULED) {
            return "refused: this is a CI machine (CI or GITHUB_ACTIONS is set) and ${VARIABLE} is not '${SCHEDULED}'. " +
                    "Only scripts/demo-drift.sh, in the scheduled workflow, calls SK's DEMO from CI"
        }
        null
    }

    static void check(Map<String, String> environment) {
        String refusal = refusal(environment)
        if (refusal) {
            throw new IllegalStateException(refusal)
        }
    }
}
