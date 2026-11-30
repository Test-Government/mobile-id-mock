#!/bin/sh
# Turns the result of one run of `./gradlew demoSync` into the verdict the publishing gate reads
# (scripts/drift-gate.sh). It calls nothing: scripts/demo-drift.sh runs the probe and then this.
#
#   sh scripts/drift-verdict.sh RESULT GRADLE_EXIT OUT_DIR
#
# RESULT is build/reports/demo-sync.json (demo/SyncOutcome), GRADLE_EXIT the exit code of the
# task. OUT_DIR/verdict.json is written:
#
#   verdict       match | drift | no-verdict (DEMO did not answer, or something in front of it
#                 did) | broken (the probe did not work: this is no statement about DEMO)
#   checkedAt     the time of this run, UTC
#   commit        the commit the probe ran from
#   fixturesTree  the git tree of src/test/resources/demo in that commit: what was compared
#   probeTree     the git tree of src/test/groovy/ee/testgov/mobileidmock/demo in that commit:
#                 the code that sent the cases and compared the answers
#   demoVersion   DEMO's version line (absent without a verdict)
#   requests      how many requests were sent
#   drift         the names of the cases that differ
#   reason        for `broken`: what went wrong
#
# It exits 0 for match, drift and no-verdict. It exits 1 for `broken`, which it writes whenever
# the result is no check that ran to an end: no result file, a result that is no check of at
# least the core cases, a result the exit code contradicts, a probe that threw, fixtures or
# probe code that differ from the commit. The gate refuses a `broken` verdict, so a probe that
# breaks closes publishing instead of leaving an older match in force.
set -eu
cd "$(dirname "$0")/.."

fixtures=src/test/resources/demo
probe=src/test/groovy/ee/testgov/mobileidmock/demo

[ $# -eq 3 ] || {
    printf 'drift-verdict: usage: drift-verdict.sh RESULT GRADLE_EXIT OUT_DIR\n' >&2
    exit 2
}
result=$1
gradle_exit=$2
out=$3

commit=$(git rev-parse HEAD)
tree=$(git rev-parse "HEAD:$fixtures")
probe_tree=$(git rev-parse "HEAD:$probe")
checked=${DRIFT_NOW:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}
mkdir -p "$out"

# write VERDICT REASON [RESULT]: the verdict file, with the facts of the result when there is one.
write() {
    jq --arg verdict "$1" --arg reason "$2" --arg checkedAt "$checked" --arg commit "$commit" \
        --arg tree "$tree" --arg probe "$probe_tree" \
        '{verdict: $verdict, checkedAt: $checkedAt, commit: $commit, fixturesTree: $tree, probeTree: $probe}
         + (if type == "object" and .demoVersion then {demoVersion: .demoVersion} else {} end)
         + (if type == "object" then {requests: (.requests // 0), drift: (.drift // [])} else {} end)
         + (if $reason != "" then {reason: $reason} else {} end)' "${3:--n}" > "$out/verdict.json"
    cat "$out/verdict.json"
}

broken() {
    printf 'drift-verdict: broken: %s\n' "$*" >&2
    write broken "$*" > /dev/null
    exit 1
}

[ -s "$result" ] || broken "no result file $result: the probe did not get as far as an outcome (exit code $gradle_exit)"
jq --exit-status 'type == "object"' "$result" > /dev/null 2>&1 || broken "$result is not a JSON object"
outcome=$(jq --raw-output '.outcome // ""' "$result")
mode=$(jq --raw-output '.mode // ""' "$result")
scope=$(jq --raw-output '.scope // ""' "$result")

[ "$mode" = check ] || broken "the result is of mode '$mode': only a check is a verdict"
case $scope in
    core | full) ;;
    *) broken "the result is of scope '$scope': a verdict needs the core cases at least" ;;
esac
case $outcome in
    match | no-verdict)
        [ "$gradle_exit" = 0 ] || broken "the result says '$outcome' but the task ended with exit code $gradle_exit"
        ;;
    drift)
        [ "$gradle_exit" != 0 ] || broken "the result says 'drift' but the task ended with exit code 0"
        ;;
    broken) broken "the probe threw: $(jq --raw-output '.error // "no error recorded"' "$result")" ;;
    *) broken "the result has the outcome '$outcome', which is none of match, drift, no-verdict, broken" ;;
esac

# What was compared, and what compared it, are the committed files, or the tree hashes say nothing.
[ -z "$(git status --porcelain -- "$fixtures" "$probe")" ] \
    || broken "$fixtures or $probe differs from the commit: a verdict is about committed fixtures and a committed probe"

write "$outcome" '' "$result"
