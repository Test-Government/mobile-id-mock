#!/bin/sh
# Turns the result of one run of `./gradlew demoSync` into the verdict the publishing gate reads
# (scripts/drift-gate.sh). It calls nothing: scripts/demo-drift.sh runs the probe and then this.
#
#   sh scripts/drift-verdict.sh RESULT GRADLE_EXIT OUT_DIR
#
# RESULT is build/reports/demo-sync.json (demo/SyncOutcome), GRADLE_EXIT the exit code of the
# task. OUT_DIR/verdict.json is written:
#
#   verdict       match | drift | no-verdict (DEMO did not answer, or answered 5xx)
#   checkedAt     the time of this run, UTC
#   commit        the commit the probe ran from
#   fixturesTree  the git tree of src/test/resources/demo in that commit: what was compared
#   demoVersion   DEMO's version line (absent without a verdict)
#   requests      how many requests were sent
#   drift         the names of the cases that differ
#
# It exits 0 for each of the three verdicts and 1 when there is none to write: no result file, a
# result that is no check of at least the core cases, or a result the exit code contradicts.
set -eu
cd "$(dirname "$0")/.."

fail() {
    printf 'drift-verdict: %s\n' "$*" >&2
    exit 1
}

[ $# -eq 3 ] || fail "usage: drift-verdict.sh RESULT GRADLE_EXIT OUT_DIR"
result=$1
gradle_exit=$2
out=$3

[ -s "$result" ] || fail "no result file $result: the probe did not get as far as an outcome (exit code $gradle_exit)"
jq --exit-status 'type == "object"' "$result" > /dev/null 2>&1 || fail "$result is not a JSON object"
outcome=$(jq --raw-output '.outcome // ""' "$result")
mode=$(jq --raw-output '.mode // ""' "$result")
scope=$(jq --raw-output '.scope // ""' "$result")

[ "$mode" = check ] || fail "the result is of mode '$mode': only a check is a verdict"
case $scope in
    core | full) ;;
    *) fail "the result is of scope '$scope': a verdict needs the core cases at least" ;;
esac
case $outcome in
    match | no-verdict)
        [ "$gradle_exit" = 0 ] || fail "the result says '$outcome' but the task ended with exit code $gradle_exit"
        ;;
    drift)
        [ "$gradle_exit" != 0 ] || fail "the result says 'drift' but the task ended with exit code 0"
        ;;
    *) fail "the result has the outcome '$outcome', which is none of match, drift, no-verdict" ;;
esac

commit=$(git rev-parse HEAD)
tree=$(git rev-parse 'HEAD:src/test/resources/demo')
# The fixtures that were compared are the committed ones, or the tree hash says nothing.
[ -z "$(git status --porcelain -- src/test/resources/demo)" ] \
    || fail "src/test/resources/demo differs from the commit: a verdict is about committed fixtures"
checked=${DRIFT_NOW:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}

mkdir -p "$out"
jq --arg verdict "$outcome" --arg checkedAt "$checked" --arg commit "$commit" --arg tree "$tree" \
    '{verdict: $verdict, checkedAt: $checkedAt, commit: $commit, fixturesTree: $tree}
     + (if .demoVersion then {demoVersion: .demoVersion} else {} end)
     + {requests: (.requests // 0), drift: (.drift // [])}' "$result" > "$out/verdict.json"
cat "$out/verdict.json"
