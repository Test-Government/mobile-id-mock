#!/bin/sh
# Tests of the verdict and the publishing gate, part of `devbox run ci`: scripts/drift-verdict.sh
# and scripts/drift-gate.sh against made-up results and verdicts. No network, no DEMO, no GitHub.
set -eu
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# expect CODE TEXT NAME COMMAND...: the command ends with CODE and its output contains TEXT.
expect() {
    want=$1
    text=$2
    name=$3
    shift 3
    code=0
    "$@" > "$work/out" 2>&1 || code=$?
    if [ "$code" != "$want" ]; then
        printf 'FAILED: %s: exit code %s, expected %s\n' "$name" "$code" "$want"
        sed 's/^/    /' "$work/out"
        failures=$((failures + 1))
    elif ! grep -qF -- "$text" "$work/out"; then
        printf 'FAILED: %s: the output lacks "%s"\n' "$name" "$text"
        sed 's/^/    /' "$work/out"
        failures=$((failures + 1))
    else
        printf 'passed: %s\n' "$name"
    fi
}

# --- scripts/drift-verdict.sh ---------------------------------------------------------------

result() {
    printf '%s\n' "$1" > "$work/result.json"
}

verdict_of() {
    sh scripts/drift-verdict.sh "$work/result.json" "$1" "$work/verdict"
}

tree=$(git rev-parse 'HEAD:src/test/resources/demo')

result '{"outcome":"match","mode":"check","scope":"core","requests":14,"demoVersion":"Version: 1","drift":[]}'
expect 0 '"verdict": "match"' "verdict: a match" verdict_of 0
expect 0 "\"fixturesTree\": \"$tree\"" "verdict: carries the tree of the committed fixtures" verdict_of 0
expect 0 "\"commit\": \"$(git rev-parse HEAD)\"" "verdict: carries the commit" verdict_of 0
expect 0 '"demoVersion": "Version: 1"' "verdict: carries DEMO's version line" verdict_of 0
expect 1 "exit code 1" "verdict: a match the exit code contradicts is none" verdict_of 1

result '{"outcome":"drift","mode":"check","scope":"core","requests":14,"demoVersion":"Version: 2","drift":["version"]}'
expect 0 '"verdict": "drift"' "verdict: drift, with the failing task it comes from" verdict_of 1
expect 1 "exit code 0" "verdict: drift from a task that passed is none" verdict_of 0

result '{"outcome":"no-verdict","mode":"check","scope":"core","requests":2,"drift":[]}'
expect 0 '"verdict": "no-verdict"' "verdict: DEMO did not answer" verdict_of 0

result '{"outcome":"match","mode":"check","scope":"full","requests":72,"demoVersion":"Version: 1","drift":[]}'
expect 0 '"verdict": "match"' "verdict: every case is a proof as well" verdict_of 0

result '{"outcome":"match","mode":"check","scope":"case","requests":2,"demoVersion":"Version: 1","drift":[]}'
expect 1 "scope 'case'" "verdict: one case is no proof" verdict_of 0

result '{"outcome":"harvested","mode":"harvest","scope":"full","requests":72,"demoVersion":"Version: 1","drift":[]}'
expect 1 "mode 'harvest'" "verdict: a harvest is no check" verdict_of 0

result '{"outcome":"fine","mode":"check","scope":"core"}'
expect 1 "outcome 'fine'" "verdict: an unknown outcome is none" verdict_of 0

result 'not json'
expect 1 "not a JSON object" "verdict: a result that cannot be read" verdict_of 0

rm -f "$work/result.json"
expect 1 "no result file" "verdict: no result file (the probe broke)" verdict_of 1

# --- scripts/drift-gate.sh ------------------------------------------------------------------

now=1800000000 # 2027-01-15T08:00:00Z
here=1111111111111111111111111111111111111111
other=2222222222222222222222222222222222222222

# verdict FILE VERDICT DAYS_AGO [TREE]
verdict() {
    seconds=$((now - $3 * 86400))
    jq --null-input --arg v "$2" --argjson t "$seconds" --arg tree "${4:-$here}" \
        '{verdict: $v, checkedAt: ($t | todateiso8601), commit: "c", fixturesTree: $tree, demoVersion: "Version: 1", requests: 14, drift: (if $v == "drift" then ["version"] else [] end)}' \
        > "$work/verdicts/$1.json"
}

fresh() {
    rm -rf "$work/verdicts"
    mkdir -p "$work/verdicts"
}

gate() {
    DRIFT_VERDICTS_DIR="$work/verdicts" DRIFT_OPEN_ISSUES="${issues:-0}" DRIFT_FIXTURES_TREE="$here" DRIFT_NOW="$now" \
        sh scripts/drift-gate.sh
}

issues=0
fresh
verdict 01 match 1
expect 0 "PASSED" "gate: a match of yesterday for these fixtures, no issue" gate

fresh
verdict 01 match 8
expect 0 "PASSED" "gate: a match of 8 days ago is still good" gate

fresh
verdict 01 match 9
expect 1 "9 days old, more than 8" "gate: a match of 9 days ago is stale" gate

fresh
expect 1 "no run of demo-drift.yml on main has left a verdict" "gate: no verdict at all" gate

fresh
verdict 01 drift 1
verdict 02 match 8
expect 1 "the newest verdict is 'drift'" "gate: drift, though the run before matched" gate

fresh
verdict 01 no-verdict 1
verdict 02 match 8
expect 0 "PASSED" "gate: a run without a verdict is passed over, the match before it counts" gate

fresh
verdict 01 no-verdict 1
verdict 02 match 9
expect 1 "9 days old" "gate: and lets that match age" gate

fresh
verdict 01 no-verdict 1
verdict 02 drift 8
verdict 03 match 15
expect 1 "the newest verdict is 'drift'" "gate: a run without a verdict does not hide a drift" gate

fresh
verdict 01 no-verdict 1
expect 1 "no run of demo-drift.yml on main has left a verdict" "gate: only runs without a verdict" gate

fresh
verdict 01 match 1 "$other"
expect 1 "the fixtures changed since DEMO was compared" "gate: a match for other fixtures" gate

fresh
verdict 01 match 1
issues=1
expect 1 "1 issue(s) labelled sk-drift are open" "gate: a match, but an sk-drift issue is open" gate
issues=x
expect 1 "not a number" "gate: an issue count that cannot be read" gate
issues=0

fresh
printf 'not json\n' > "$work/verdicts/01.json"
verdict 02 match 1
expect 1 "cannot be read" "gate: a verdict file that is no JSON" gate

fresh
printf '{"verdict":"ok"}\n' > "$work/verdicts/01.json"
expect 1 "none of match, drift, no-verdict" "gate: an unknown verdict" gate

fresh
printf '{"verdict":"match","checkedAt":"yesterday","fixturesTree":"%s"}\n' "$here" > "$work/verdicts/01.json"
expect 1 "is not a UTC time" "gate: a verdict without a readable time" gate

fresh
verdict 01 match -2
expect 1 "is in the future" "gate: a verdict from the future" gate

fresh
verdict 01 match 1
expect 1 "not a number of days" "gate: a limit that is no number" env DRIFT_MAX_AGE_DAYS=soon DRIFT_VERDICTS_DIR="$work/verdicts" DRIFT_OPEN_ISSUES=0 DRIFT_FIXTURES_TREE="$here" DRIFT_NOW="$now" sh scripts/drift-gate.sh
expect 0 "PASSED" "gate: a longer limit when asked" env DRIFT_MAX_AGE_DAYS=30 DRIFT_VERDICTS_DIR="$work/verdicts" DRIFT_OPEN_ISSUES=0 DRIFT_FIXTURES_TREE="$here" DRIFT_NOW="$((now + 20 * 86400))" sh scripts/drift-gate.sh

# Without the test's inputs and without a token the gate has nothing to go on: it refuses.
expect 1 "REFUSED" "gate: no token" env -u GH_TOKEN -u DRIFT_VERDICTS_DIR sh scripts/drift-gate.sh

# --- scripts/demo-drift.sh ------------------------------------------------------------------

expect 1 "refused" "demo-drift: refuses to call DEMO outside the scheduled workflow" env -u GITHUB_ACTIONS -u GITHUB_EVENT_NAME sh scripts/demo-drift.sh
expect 1 "refused" "demo-drift: refuses on a pull request" env GITHUB_ACTIONS=true GITHUB_EVENT_NAME=pull_request sh scripts/demo-drift.sh

if [ "$failures" -ne 0 ]; then
    printf '\ndrift-test: %s case(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\ndrift-test: all cases passed\n'
