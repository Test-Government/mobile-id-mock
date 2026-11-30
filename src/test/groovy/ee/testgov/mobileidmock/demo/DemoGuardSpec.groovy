package ee.testgov.mobileidmock.demo

import spock.lang.Specification

/** Where the probe of DEMO refuses to run, without running it. */
class DemoGuardSpec extends Specification {

    def "on a CI machine the probe runs only for the scheduled workflow's script"() {
        expect:
        (DemoGuard.refusal(environment) == null) == allowed

        where:
        environment                                                    || allowed
        [:]                                                            || true
        [HOME: "/home/somebody"]                                       || true
        [CI: "true"]                                                   || false
        [GITHUB_ACTIONS: "true"]                                       || false
        [CI: "true", GITHUB_ACTIONS: "true"]                           || false
        [CI: "true", GITHUB_ACTIONS: "true", DEMO_SYNC_IN_CI: ""]      || false
        [CI: "true", GITHUB_ACTIONS: "true", DEMO_SYNC_IN_CI: "1"]     || false
        [CI: "true", GITHUB_ACTIONS: "true", DEMO_SYNC_IN_CI: "demo-drift"] || true
        [GITHUB_ACTIONS: "true", DEMO_SYNC_IN_CI: "demo-drift"]        || true
    }

    def "a refusal is thrown before anything else happens"() {
        when:
        DemoGuard.check([CI: "true"])

        then:
        def e = thrown(IllegalStateException)
        e.message.contains("DEMO_SYNC_IN_CI")

        when:
        DemoGuard.check([:])

        then:
        noExceptionThrown()
    }
}
