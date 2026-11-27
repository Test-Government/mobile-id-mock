package ee.testgov.mobileidmock.demo

import spock.lang.Specification
import spock.lang.TempDir

import java.nio.file.Files
import java.nio.file.Path

/** The result file of the DEMO check, without DEMO: what a program reads to tell the outcomes apart. */
class SyncOutcomeSpec extends Specification {

    @TempDir
    Path directory

    private Map result() {
        Template.JSON.readValue(Files.readString(directory.resolve(SyncOutcome.RESULT)), Map)
    }

    def "a comparison without a difference is a match, with one it is drift"() {
        expect:
        SyncOutcome.ofCheck([]) == "match"
        SyncOutcome.ofCheck(["certificate-ok"]) == "drift"
    }

    def "the scope is core unless every case or one case was asked for"() {
        expect:
        SyncOutcome.scope(harvest, property, only) == scope

        where:
        harvest | property | only      || scope
        false   | "core"   | null      || "core"
        false   | null     | null      || "core"
        false   | "full"   | null      || "full"
        true    | "core"   | null      || "full"
        false   | "core"   | "version" || "case"
        true    | "full"   | "version" || "case"
    }

    def "a match is written with the version and the number of requests"() {
        when:
        SyncOutcome.write(directory, SyncOutcome.MATCH, false, "core", 14, "Version: 1. Built: today", [], ["no drift"])

        then:
        result() == [outcome: "match", mode: "check", scope: "core", requests: 14, demoVersion: "Version: 1. Built: today", drift: []]
        Files.readString(directory.resolve(SyncOutcome.REPORT)) == "no drift\n"
    }

    def "drift names the cases that differ"() {
        when:
        SyncOutcome.write(directory, SyncOutcome.DRIFT, false, "core", 14, "Version: 2. Built: today",
                ["certificate-ok", "version"], ["DRIFT in 2 cases:", "certificate-ok:", "version:"])

        then:
        result().outcome == "drift"
        result().drift == ["certificate-ok", "version"]
    }

    def "a DEMO that did not answer is no verdict, and no version is made up"() {
        when:
        SyncOutcome.write(directory, SyncOutcome.NO_VERDICT, false, "core", 3, null, [], ["DEMO unavailable after 3 requests: HTTP 503"])

        then:
        result() == [outcome: "no-verdict", mode: "check", scope: "core", requests: 3, drift: []]
    }

    def "a run replaces the files of the run before"() {
        given:
        SyncOutcome.write(directory, SyncOutcome.MATCH, false, "core", 14, "Version: 1. Built: today", [], ["no drift"])

        when:
        SyncOutcome.write(directory, SyncOutcome.NO_VERDICT, false, "core", 0, null, [], ["DEMO unavailable"])

        then:
        result().outcome == "no-verdict"
        !result().containsKey("demoVersion")
        Files.readString(directory.resolve(SyncOutcome.REPORT)) == "DEMO unavailable\n"
    }
}
