#!/bin/sh
# Tests of the verdict and the publishing gate, part of `devbox run ci`: scripts/drift-verdict.sh
# in a made-up repository, scripts/drift-gate.sh against made-up verdicts and runs,
# scripts/demo-drift.sh in a copy whose ./gradlew is a stand-in, and scripts/drift-issue.sh with a
# stand-in for gh. No network, no DEMO, no GitHub.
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
#
# In a repository of its own, with one file where the fixtures are and one where the probe is:
# the verdict is about committed files, and this checkout may have others being worked on.

fixtures_dir=src/test/resources/demo
probe_dir=src/test/groovy/ee/testgov/mobileidmock/demo
made_up=$work/made-up
mkdir -p "$made_up/scripts" "$made_up/$fixtures_dir" "$made_up/$probe_dir"
cp scripts/drift-verdict.sh "$made_up/scripts/"
printf 'a fixture\n' > "$made_up/$fixtures_dir/version.json"
printf 'the probe\n' > "$made_up/$probe_dir/DemoCase.groovy"
git -C "$made_up" init --quiet
git -C "$made_up" add .
git -C "$made_up" -c user.name=test -c user.email=test@example.invalid commit --quiet --message 'a made-up commit'

result() {
    printf '%s\n' "$1" > "$work/result.json"
}

verdict_of() {
    sh "$made_up/scripts/drift-verdict.sh" "$work/result.json" "$1" "$work/verdict"
}

# The file a run left, whatever the script's exit code was.
verdict_file_of() {
    rm -rf "$work/verdict"
    verdict_of "$1" > /dev/null 2>&1 || true
    cat "$work/verdict/verdict.json"
}

result '{"outcome":"match","mode":"check","scope":"core","requests":14,"demoVersion":"Version: 1","drift":[]}'
expect 0 '"verdict": "match"' "verdict: a match" verdict_of 0
expect 0 "\"fixturesTree\": \"$(git -C "$made_up" rev-parse "HEAD:$fixtures_dir")\"" "verdict: carries the tree of the committed fixtures" verdict_of 0
expect 0 "\"probeTree\": \"$(git -C "$made_up" rev-parse "HEAD:$probe_dir")\"" "verdict: carries the tree of the committed probe" verdict_of 0
expect 0 "\"commit\": \"$(git -C "$made_up" rev-parse HEAD)\"" "verdict: carries the commit" verdict_of 0
expect 0 '"demoVersion": "Version: 1"' "verdict: carries DEMO's version line" verdict_of 0
expect 1 "exit code 1" "verdict: a match the exit code contradicts is none" verdict_of 1
expect 0 '"verdict": "broken"' "verdict: and the file says broken" verdict_file_of 1

result '{"outcome":"drift","mode":"check","scope":"core","requests":14,"demoVersion":"Version: 2","drift":["version"]}'
expect 0 '"verdict": "drift"' "verdict: drift, with the failing task it comes from" verdict_of 1
expect 1 "exit code 0" "verdict: drift from a task that passed is none" verdict_of 0

result '{"outcome":"no-verdict","mode":"check","scope":"core","requests":2,"drift":[]}'
expect 0 '"verdict": "no-verdict"' "verdict: DEMO did not answer" verdict_of 0

result '{"outcome":"broken","mode":"check","scope":"core","requests":3,"drift":[],"error":"java.lang.NullPointerException: no version"}'
expect 1 "the probe threw: java.lang.NullPointerException: no version" "verdict: a probe that threw is broken" verdict_of 1
expect 0 '"reason": "the probe threw: java.lang.NullPointerException: no version"' "verdict: and the file says why" verdict_file_of 1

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
expect 0 '"verdict": "broken"' "verdict: and the file says broken" verdict_file_of 0

rm -f "$work/result.json"
expect 1 "no result file" "verdict: no result file (the probe broke)" verdict_of 1
expect 0 '"verdict": "broken"' "verdict: and the file says broken" verdict_file_of 1

result '{"outcome":"match","mode":"check","scope":"core","requests":14,"demoVersion":"Version: 1","drift":[]}'
printf 'the probe, being changed\n' > "$made_up/$probe_dir/DemoCase.groovy"
expect 1 "differs from the commit" "verdict: a probe that is not the committed one proves nothing" verdict_of 0
git -C "$made_up" checkout --quiet -- .
printf 'a fixture, being changed\n' > "$made_up/$fixtures_dir/version.json"
expect 1 "differs from the commit" "verdict: nor do fixtures that are not the committed ones" verdict_of 0
git -C "$made_up" checkout --quiet -- .

# --- scripts/drift-gate.sh, the rules -------------------------------------------------------
#
# Exit code 10 is a refusal: the gate worked and the answer is no. Exit code 1 is a gate that
# could not work. scripts/publish.sh treats the two differently.

now=1800000000 # 2027-01-15T08:00:00Z
here=1111111111111111111111111111111111111111
other=2222222222222222222222222222222222222222
probe=3333333333333333333333333333333333333333

# verdict FILE VERDICT DAYS_AGO [FIXTURES_TREE [PROBE_TREE]]
verdict() {
    seconds=$((now - $3 * 86400))
    jq --null-input --arg v "$2" --argjson t "$seconds" --arg tree "${4:-$here}" --arg probe "${5:-$probe}" \
        '{verdict: $v, checkedAt: ($t | todateiso8601), commit: "c", fixturesTree: $tree, probeTree: $probe, demoVersion: "Version: 1", requests: 14, drift: (if $v == "drift" then ["version"] else [] end)}
         + (if $v == "broken" then {reason: "the probe threw"} else {} end)' \
        > "$work/verdicts/$1.json"
}

fresh() {
    rm -rf "$work/verdicts"
    mkdir -p "$work/verdicts"
}

gate() {
    DRIFT_VERDICTS_DIR="$work/verdicts" DRIFT_OPEN_ISSUES="${issues:-0}" DRIFT_FIXTURES_TREE="$here" DRIFT_PROBE_TREE="$probe" DRIFT_NOW="$now" \
        sh scripts/drift-gate.sh --test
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
expect 10 "9 days old, more than 8" "gate: a match of 9 days ago is stale" gate

fresh
expect 10 "no run of demo-drift.yml on main has left a verdict" "gate: no verdict at all" gate

fresh
verdict 01 drift 1
verdict 02 match 8
expect 10 "the newest verdict is 'drift'" "gate: drift, though the run before matched" gate

fresh
verdict 01 no-verdict 1
verdict 02 match 8
expect 0 "PASSED" "gate: a run without an answer from DEMO is passed over, the match before it counts" gate

fresh
verdict 01 no-verdict 1
verdict 02 match 9
expect 10 "9 days old" "gate: and lets that match age" gate

fresh
verdict 01 no-verdict 1
verdict 02 drift 8
verdict 03 match 15
expect 10 "the newest verdict is 'drift'" "gate: a run without an answer does not hide a drift" gate

fresh
verdict 01 no-verdict 1
expect 10 "no run of demo-drift.yml on main has left a verdict" "gate: only runs without an answer" gate

fresh
verdict 01 broken 1
verdict 02 match 2
expect 10 "the newest verdict is 'broken'" "gate: a probe that broke is not passed over, though the run before matched" gate

fresh
printf '{"unusable":"run 7 of 2027-01-14T04:17:00Z ended with '\''failure'\'': the probe broke"}\n' > "$work/verdicts/01.json"
verdict 02 match 2
expect 10 "run 7 of 2027-01-14T04:17:00Z ended with 'failure'" "gate: a run that failed is not passed over, though the run before matched" gate

fresh
verdict 01 match 1
printf '{"unusable":"run 6 ended with '\''failure'\''"}\n' > "$work/verdicts/02.json"
expect 0 "PASSED" "gate: a run that failed before the newest match is history" gate

fresh
verdict 01 match 1 "$other"
expect 10 "the fixtures changed since DEMO was compared" "gate: a match for other fixtures" gate

fresh
verdict 01 match 1 "$here" "$other"
expect 10 "the code that compares changed since DEMO was compared" "gate: a match reached by other probe code" gate

fresh
jq --null-input --argjson t "$((now - 86400))" --arg tree "$here" \
    '{verdict: "match", checkedAt: ($t | todateiso8601), commit: "c", fixturesTree: $tree}' > "$work/verdicts/01.json"
expect 10 "the code that compares changed since DEMO was compared" "gate: a match that does not say which probe reached it" gate

fresh
verdict 01 match 1
issues=1
expect 10 "1 issue(s) labelled sk-drift are open" "gate: a match, but an sk-drift issue is open" gate
issues=x
expect 1 "FAILED: the number of open sk-drift issues is 'x'" "gate: an issue count that cannot be read is a gate that failed" gate
issues=0

fresh
printf 'not json\n' > "$work/verdicts/01.json"
verdict 02 match 1
expect 10 "cannot be read" "gate: a verdict file that is no JSON is not passed over" gate

fresh
printf '{"verdict":"ok"}\n' > "$work/verdicts/01.json"
verdict 02 match 1
expect 10 "none of match, drift, no-verdict, broken" "gate: an unknown verdict is not passed over" gate

fresh
printf '{"verdict":"match","checkedAt":"yesterday","fixturesTree":"%s"}\n' "$here" > "$work/verdicts/01.json"
expect 10 "is not a UTC time" "gate: a verdict without a readable time" gate

fresh
verdict 01 match -2
expect 10 "is in the future" "gate: a verdict from the future" gate

fresh
verdict 01 match 1
expect 1 "FAILED: DRIFT_MAX_AGE_DAYS is 'soon'" "gate: a limit that is no number is a gate that failed" \
    env DRIFT_MAX_AGE_DAYS=soon DRIFT_VERDICTS_DIR="$work/verdicts" DRIFT_OPEN_ISSUES=0 DRIFT_FIXTURES_TREE="$here" DRIFT_PROBE_TREE="$probe" DRIFT_NOW="$now" sh scripts/drift-gate.sh --test
expect 0 "PASSED" "gate: a longer limit when asked" \
    env DRIFT_MAX_AGE_DAYS=30 DRIFT_VERDICTS_DIR="$work/verdicts" DRIFT_OPEN_ISSUES=0 DRIFT_FIXTURES_TREE="$here" DRIFT_PROBE_TREE="$probe" DRIFT_NOW="$((now + 20 * 86400))" sh scripts/drift-gate.sh --test

# Without the test's inputs and without a token the gate cannot work: a failure, not a refusal.
expect 1 "FAILED: GH_TOKEN is not set" "gate: no token is a gate that failed" env -u GH_TOKEN -u DRIFT_VERDICTS_DIR sh scripts/drift-gate.sh --test

# The live call, as scripts/publish.sh makes it: no --test. The inputs above are then no inputs:
# with every one of them set to what passed a moment ago the gate fails, and so it does for each
# of them alone. It fails before it asks anything: no token is given here, and it is not missed.
fresh
verdict 01 match 1
expect 0 "PASSED" "gate: these inputs pass with --test" gate
expect 1 "FAILED: the environment has DRIFT_" "gate: and without --test the same inputs are a gate that failed, not one that passed" \
    env -u GH_TOKEN DRIFT_VERDICTS_DIR="$work/verdicts" DRIFT_OPEN_ISSUES=0 DRIFT_FIXTURES_TREE="$here" DRIFT_PROBE_TREE="$probe" DRIFT_NOW="$now" \
    sh scripts/drift-gate.sh
for input in DRIFT_VERDICTS_DIR="$work/verdicts" DRIFT_OPEN_ISSUES=0 DRIFT_FIXTURES_TREE="$here" DRIFT_PROBE_TREE="$probe" \
    DRIFT_NOW="$now" DRIFT_MAIN_REF=HEAD DRIFT_MAX_AGE_DAYS=3650 DRIFT_ANYTHING=1 DRIFT_OPEN_ISSUES=; do
    expect 1 "FAILED: the environment has ${input%%=*}:" "gate: without --test, ${input%%=*} alone fails the gate" \
        env -u GH_TOKEN "$input" sh scripts/drift-gate.sh
done
expect 1 "FAILED: usage" "gate: an argument it does not know" sh scripts/drift-gate.sh --tset

# --- scripts/drift-gate.sh, reading the runs ------------------------------------------------
#
# The same script with a stand-in for gh first on the PATH: it answers `gh run list` with
# $GH_STUB/runs.json, `gh run download N` with $GH_STUB/run-N/verdict.json, failing when that
# file is not there, and `gh issue list` with 0. "main" is this commit.

mkdir -p "$work/bin"
cat > "$work/bin/gh" << 'STAND_IN'
#!/bin/sh
case "$1 $2" in
    "run list")
        [ ! -f "$GH_STUB/list-fails" ] || { echo "HTTP 502" >&2; exit 1; }
        cat "$GH_STUB/runs.json"
        ;;
    "run download")
        while [ $# -gt 0 ]; do
            [ "$1" != --dir ] || dir=$2
            shift
        done
        run=$(basename "$dir" | sed 's/^run-//')
        [ -f "$GH_STUB/run-$run/verdict.json" ] || { echo "no valid artifacts found to download" >&2; exit 1; }
        mkdir -p "$dir"
        cp "$GH_STUB/run-$run/verdict.json" "$dir/"
        ;;
    "issue list") echo 0 ;;
    *) echo "gh stand-in: unexpected: $*" >&2; exit 64 ;;
esac
STAND_IN
chmod +x "$work/bin/gh"

head=$(git rev-parse HEAD)
stranger=4444444444444444444444444444444444444444
GH_STUB=$work/gh
export GH_STUB

runs() {
    rm -rf "$GH_STUB"
    mkdir -p "$GH_STUB"
    printf '[]\n' > "$GH_STUB/runs.json"
}

# run ID DAYS_AGO CONCLUSION [VERDICT [SHA [EVENT [BRANCH [ATTEMPT]]]]]: a run in the list and,
# with VERDICT, the verdict file it left.
run() {
    seconds=$((now - $2 * 86400))
    jq --argjson id "$1" --argjson t "$seconds" --arg conclusion "$3" --arg sha "${5:-$head}" \
        --arg event "${6:-schedule}" --arg branch "${7:-main}" --argjson attempt "${8:-1}" \
        '. + [{databaseId: $id, event: $event, headBranch: $branch, headSha: $sha, createdAt: ($t | todateiso8601), conclusion: $conclusion, attempt: $attempt}]' \
        "$GH_STUB/runs.json" > "$GH_STUB/runs.new"
    mv "$GH_STUB/runs.new" "$GH_STUB/runs.json"
    if [ -n "${4:-}" ]; then
        mkdir -p "$GH_STUB/run-$1"
        jq --null-input --arg v "$4" --argjson t "$seconds" --arg tree "$here" --arg probe "$probe" --arg sha "${5:-$head}" \
            '{verdict: $v, checkedAt: ($t | todateiso8601), commit: $sha, fixturesTree: $tree, probeTree: $probe, drift: []}' \
            > "$GH_STUB/run-$1/verdict.json"
    fi
}

gate_runs() {
    PATH="$work/bin:$PATH" GH_TOKEN=stand-in GITHUB_REPOSITORY=Test-Government/mobile-id-mock DRIFT_MAIN_REF=HEAD \
        DRIFT_FIXTURES_TREE="$here" DRIFT_PROBE_TREE="$probe" DRIFT_NOW="$now" sh scripts/drift-gate.sh --test
}

runs
run 11 1 success match
expect 0 "PASSED" "runs: a run of main that ended well with a match" gate_runs

runs
run 12 1 failure
run 11 2 success match
expect 10 "run 12 of 2027-01-14T08:00:00Z ended with 'failure'" "runs: a failed run after the match closes the gate" gate_runs

runs
run 12 1 cancelled
run 11 2 success match
expect 10 "ended with 'cancelled'" "runs: so does a cancelled one" gate_runs

runs
run 12 1 success
run 11 2 success match
expect 10 "run 12 of 2027-01-14T08:00:00Z left no verdict file that could be fetched" "runs: a run that ended well without a verdict file closes the gate" gate_runs

runs
run 12 1 success no-verdict
run 11 2 success match
expect 0 "PASSED" "runs: only a verdict file that says no-verdict is passed over" gate_runs

runs
run 12 1 success broken
run 11 2 success match
expect 10 "the newest verdict is 'broken'" "runs: a verdict file that says broken closes the gate" gate_runs

runs
run 12 1 failure
run 13 0 success match
expect 0 "PASSED" "runs: a failed run before the newest match is history" gate_runs

runs
run 12 1 success match "$head" schedule main 2
expect 10 "run 12 of 2027-01-14T08:00:00Z is attempt 2" "runs: a re-run is no proof" gate_runs

runs
run 12 1 success match "$stranger" workflow_dispatch main
expect 10 "no run of demo-drift.yml on main has left a verdict" "runs: a match from a commit that is not on main counts for nothing" gate_runs

runs
run 12 1 success match "$stranger" workflow_dispatch main
run 11 2 success drift
expect 10 "the newest verdict is 'drift'" "runs: and does not hide the drift before it" gate_runs

runs
run 12 1 success match "$head" pull_request main
run 13 1 success match "$head" workflow_dispatch feature
expect 10 "no run of demo-drift.yml on main has left a verdict" "runs: a pull request's run and a branch's run count for nothing" gate_runs

runs
run 12 1 success match
jq '.commit = "5555555555555555555555555555555555555555"' "$GH_STUB/run-12/verdict.json" > "$GH_STUB/changed"
mv "$GH_STUB/changed" "$GH_STUB/run-12/verdict.json"
expect 10 "is not about $head" "runs: a verdict file about another commit than its run's" gate_runs

runs
: > "$GH_STUB/list-fails"
expect 1 "FAILED: the runs of demo-drift.yml could not be listed" "runs: GitHub does not answer: the gate failed, it did not refuse" gate_runs

runs
run 11 1 success match
expect 1 "FAILED: git has no no-such-ref here" "runs: no main to compare with: the gate failed" \
    env DRIFT_MAIN_REF=no-such-ref PATH="$work/bin:$PATH" GH_TOKEN=stand-in GITHUB_REPOSITORY=Test-Government/mobile-id-mock sh scripts/drift-gate.sh --test

# --- scripts/demo-drift.sh ------------------------------------------------------------------
#
# In a copy, so that no mistake in a guard can reach DEMO from here: the copy's ./gradlew is a
# stand-in that notes it was called and writes the result file it is told to.

sandbox=$work/sandbox
mkdir -p "$sandbox/scripts"
cp scripts/demo-drift.sh "$sandbox/scripts/"
cat > "$sandbox/gradlew" << 'STAND_IN'
#!/bin/sh
printf 'gradlew %s DEMO_SYNC_IN_CI=%s\n' "$*" "${DEMO_SYNC_IN_CI:-}" >> called
mkdir -p build/reports
[ -z "${STUB_RESULT:-}" ] || printf '%s\n' "$STUB_RESULT" > build/reports/demo-sync.json
[ -z "${STUB_RESULT:-}" ] || printf 'the report\n' > build/reports/demo-sync.txt
exit "${STUB_EXIT:-0}"
STAND_IN
chmod +x "$sandbox/gradlew"
# The verdict script reads git and the copy has none: a stand-in with the real one's contract.
cat > "$sandbox/scripts/drift-verdict.sh" << 'STAND_IN'
#!/bin/sh
mkdir -p "$3"
if [ -s "$1" ] && [ "$(jq --raw-output .outcome "$1")" != broken ]; then
    jq '{verdict: .outcome}' "$1" > "$3/verdict.json"
else
    printf '{"verdict":"broken"}\n' > "$3/verdict.json"
    exit 1
fi
STAND_IN

# demo_drift NAME=VALUE...: the copy in the workflow's environment, with the given changes.
demo_drift() {
    rm -rf "$sandbox/called" "$sandbox/build"
    env GITHUB_ACTIONS=true GITHUB_EVENT_NAME=schedule GITHUB_REPOSITORY=Test-Government/mobile-id-mock \
        GITHUB_REF=refs/heads/main GITHUB_RUN_ATTEMPT=1 "$@" sh "$sandbox/scripts/demo-drift.sh"
}

not_called() {
    if demo_drift "$@"; then
        echo "it did not refuse"
        return 1
    fi
    [ ! -e "$sandbox/called" ] || {
        echo "DEMO WOULD HAVE BEEN CALLED"
        return 1
    }
    echo "refused, and nothing was called"
}

expect 0 "refused, and nothing was called" "demo-drift: refuses outside a workflow" not_called GITHUB_ACTIONS=
expect 0 "refused, and nothing was called" "demo-drift: refuses on a pull request" not_called GITHUB_EVENT_NAME=pull_request
expect 0 "refused, and nothing was called" "demo-drift: refuses on a push" not_called GITHUB_EVENT_NAME=push
expect 0 "refused, and nothing was called" "demo-drift: refuses in a fork" not_called GITHUB_REPOSITORY=somebody/mobile-id-mock
expect 0 "refused, and nothing was called" "demo-drift: refuses without a repository" not_called GITHUB_REPOSITORY=
expect 0 "refused, and nothing was called" "demo-drift: refuses on a branch" not_called GITHUB_REF=refs/heads/feature
expect 0 "refused, and nothing was called" "demo-drift: refuses a re-run" not_called GITHUB_RUN_ATTEMPT=2
expect 0 "refused, and nothing was called" "demo-drift: refuses without an attempt number" not_called GITHUB_RUN_ATTEMPT=

called() {
    ended=0
    demo_drift "$@" > /dev/null 2>&1 || ended=$?
    printf 'exit %s, %s, verdict %s, report: %s\n' "$ended" "$(cat "$sandbox/called")" \
        "$(jq --raw-output .verdict "$sandbox/build/demo-drift/verdict.json")" "$(cat "$sandbox/build/demo-drift/report.txt")"
}

expect 0 "exit 0, gradlew demoSync DEMO_SYNC_IN_CI=demo-drift, verdict match, report: the report" \
    "demo-drift: in the workflow it runs the probe once, tells the probe so, and ends well on a match" \
    called STUB_RESULT='{"outcome":"match"}'
expect 0 "exit 0, gradlew demoSync DEMO_SYNC_IN_CI=demo-drift, verdict match" \
    "demo-drift: the repository's name in any letter case, started by a person" \
    called STUB_RESULT='{"outcome":"match"}' GITHUB_REPOSITORY=test-government/Mobile-ID-Mock GITHUB_EVENT_NAME=workflow_dispatch
expect 0 "exit 0, gradlew demoSync DEMO_SYNC_IN_CI=demo-drift, verdict drift" \
    "demo-drift: drift is no red run" called STUB_RESULT='{"outcome":"drift"}' STUB_EXIT=1
expect 0 "exit 1, gradlew demoSync DEMO_SYNC_IN_CI=demo-drift, verdict broken, report: the report" \
    "demo-drift: a probe that threw is a red run with a verdict file" called STUB_RESULT='{"outcome":"broken"}' STUB_EXIT=1
expect 0 "exit 1, gradlew demoSync DEMO_SYNC_IN_CI=demo-drift, verdict broken, report: no report" \
    "demo-drift: a probe that wrote nothing is a red run with a verdict file" called STUB_EXIT=1

# --- scripts/drift-issue.sh -----------------------------------------------------------------
#
# With a stand-in for gh that keeps the body it is given ($ISSUE_STUB/body) and what it was asked
# to do ($ISSUE_STUB/calls); `gh issue list` answers with $ISSUE_STUB/open, the open issue's
# number, when there is one. The report and the verdict file are text from outside: whatever
# they hold, the issue's Markdown is the script's.

mkdir -p "$work/issue-bin"
cat > "$work/issue-bin/gh" << 'STAND_IN'
#!/bin/sh
echo "$1 $2" >> "$ISSUE_STUB/calls"
case "$1 $2" in
    "issue list") [ ! -f "$ISSUE_STUB/open" ] || cat "$ISSUE_STUB/open" ;;
    "label create") ;;
    "issue create" | "issue comment")
        while [ $# -gt 0 ]; do
            [ "$1" != --body-file ] || cp "$2" "$ISSUE_STUB/body"
            shift
        done
        ;;
    *) echo "gh stand-in: unexpected: $*" >&2; exit 64 ;;
esac
STAND_IN
chmod +x "$work/issue-bin/gh"
ISSUE_STUB=$work/issue
export ISSUE_STUB

# issue VERDICT-JSON [OPEN-ISSUE]: runs the script for a verdict file and $work/report.txt.
issue() {
    rm -rf "$ISSUE_STUB" "$work/issue-dir"
    mkdir -p "$ISSUE_STUB" "$work/issue-dir"
    printf '%s\n' "$1" > "$work/issue-dir/verdict.json"
    [ ! -f "$work/report.txt" ] || cp "$work/report.txt" "$work/issue-dir/report.txt"
    [ -z "${2:-}" ] || printf '%s\n' "$2" > "$ISSUE_STUB/open"
    PATH="$work/issue-bin:$PATH" GH_TOKEN=stand-in GITHUB_REPOSITORY=Test-Government/mobile-id-mock GITHUB_RUN_ID=7 \
        sh scripts/drift-issue.sh "$work/issue-dir" > /dev/null || return 1
    tr '\n' ',' < "$ISSUE_STUB/calls"
    printf '\n'
}

# The body as Markdown reads it, written here a second time and independently of the script: a
# code block opens at a line of three or more backticks and `text`, and closes at the first line
# that is nothing but as many backticks or more, indented by at most three spaces. Prints what
# stands outside the block, and how many lines stand inside.
outside_the_block() {
    awk '
        !inside && !closed && /^```+text$/ { fence = length($0) - 4; inside = 1; next }
        inside {
            line = $0
            sub(/^ ? ? ?/, "", line)
            sub(/ *$/, "", line)
            if (line ~ /^`+$/ && length(line) >= fence) { inside = 0; closed = 1 } else inner++
            next
        }
        { print }
        END { print "lines in the block: " inner + 0; if (inside) print "THE BLOCK IS NOT CLOSED" }
    ' "$ISSUE_STUB/body"
}

# nothing_escapes: the made-up report below ends where the script ends it, and none of what it
# and the verdict file tried to write stands outside the block as Markdown.
nothing_escapes() {
    outside_the_block > "$work/outside"
    if grep -n -e '@nobody' -e '<img' -e 'example.invalid/escaped' -e 'NOT CLOSED' "$work/outside"; then
        return 1
    fi
    grep -c 'Nothing is published while this issue is open' "$work/outside"
    grep 'lines in the block' "$work/outside"
}

drift_verdict='{"verdict":"drift","checkedAt":"2027-01-14T04:17:00Z","commit":"1111111111111111111111111111111111111111","fixturesTree":"2222222222222222222222222222222222222222","demoVersion":"Version: 1","requests":14,"drift":["version","certificate-ok"]}'

printf 'case version: the body differs\n' > "$work/report.txt"
expect 0 "issue list,label create,issue create," "issue: drift, and none is open: the label and the issue are created" issue "$drift_verdict"
expect 0 "lines in the block: 2" "issue: the report stands in a code block" nothing_escapes
# shellcheck disable=SC2016 # the backticks are Markdown's
expect 0 '| DEMO | `Version: 1` |' "issue: with DEMO's version line" cat "$ISSUE_STUB/body"
# shellcheck disable=SC2016 # the backticks are Markdown's
expect 0 '| Cases that differ | `version, certificate-ok` |' "issue: and the cases that differ" cat "$ISSUE_STUB/body"
expect 0 "issue list,issue comment," "issue: drift, and one is open: the report is a comment on it" issue "$drift_verdict" 12

# A report that tries to end the block and write Markdown after it: fences of three, four and
# five backticks, indented and followed by spaces, tildes, and what it would like to say.
# shellcheck disable=SC2016 # the backticks are the made-up report's
{
    printf 'case version: the body differs\n'
    printf '```\n@nobody one\n````\n@nobody two\n   `````   \n@nobody three\n~~~\n@nobody four\n'
    printf '<img src="https://example.invalid/escaped">\n[a link](https://example.invalid/escaped)\n'
} > "$work/report.txt"
expect 0 "issue list,label create,issue create," "issue: a report with code fences of its own" issue "$drift_verdict"
expect 0 "lines in the block: 12" "issue: the whole of it stays inside the block, whatever fences it has" nothing_escapes
expect 0 '``````text' "issue: the block's fence is one backtick longer than the report's longest" cat "$ISSUE_STUB/body"

awk 'BEGIN { while (n++ < 100) printf "`"; print ""; print "@nobody five" }' > "$work/report.txt"
expect 0 "issue list,label create,issue create," "issue: a report with a run of a hundred backticks" issue "$drift_verdict"
expect 0 "lines in the block: 3" "issue: its backticks are replaced and the block holds" nothing_escapes

printf 'one\033[31m\rtwo\000three\n' > "$work/report.txt"
expect 0 "issue list,label create,issue create," "issue: a report with control characters" issue "$drift_verdict"
expect 0 'one[31mtwothree' "issue: they are dropped" cat "$ISSUE_STUB/body"

# A verdict file whose values try the same, through the table.
printf 'case version: the body differs\n' > "$work/report.txt"
# shellcheck disable=SC2016 # the backticks are the made-up value's
hostile=$(jq --compact-output --null-input \
    '{verdict: "drift", checkedAt: "now | @nobody", commit: "c` @nobody `", fixturesTree: "<img src=x>",
      demoVersion: "Version: 1 | @nobody\n\n# heading ` <img src=x> [a](https://example.invalid/escaped)", drift: ["a|b", "c`d"]}')
expect 0 "issue list,label create,issue create," "issue: a verdict file with Markdown in its values" issue "$hostile"
expect 0 "lines in the block: 2" "issue: the report's block is as it was" outside_the_block
# shellcheck disable=SC2016 # the backticks are Markdown's
expect 0 '| DEMO | `Version: 1 ? ?nobody  ? heading ? ?img src=x? ?a?(https://example.invalid/escaped)` |' \
    "issue: every character that could end the code span or the cell is replaced" cat "$ISSUE_STUB/body"
# shellcheck disable=SC2016 # the backticks are Markdown's
expect 0 '| Cases that differ | `a?b, c?d` |' "issue: in the names of the cases too" cat "$ISSUE_STUB/body"
# shellcheck disable=SC2016 # the backticks are Markdown's
escaped_values() {
    # A value stands in a code span, and nothing inside a code span is Markdown: outside the
    # spans and the block, the body must not have what the values held.
    outside_the_block | sed 's/`[^`]*`//g' > "$work/outside"
    if grep -n -e 'nobody' -e 'img' -e 'example.invalid/escaped' -e 'heading' "$work/outside"; then
        return 1
    fi
    echo "nothing outside the code spans"
}
expect 0 "nothing outside the code spans" "issue: and what the values held stands in code spans only" escaped_values

rm -f "$work/report.txt"
expect 0 "issue list,label create,issue create," "issue: drift without a report file" issue "$drift_verdict"
expect 0 "no report file" "issue: says that there is none" cat "$ISSUE_STUB/body"

match_verdict='{"verdict":"match","checkedAt":"2027-01-14T04:17:00Z | @nobody","commit":"c","fixturesTree":"t","drift":[]}'
expect 0 "issue list," "issue: a match, and none is open: nothing is written" issue "$match_verdict"
expect 0 "issue list,issue comment," "issue: a match, and one is open: a comment, and the issue stays open" issue "$match_verdict" 12
# shellcheck disable=SC2016 # the backticks are Markdown's
expect 0 'The scheduled check of `2027-01-14T04:17:00Z ? ?nobody` matched' "issue: with the time as a code span" cat "$ISSUE_STUB/body"
none() {
    issue "$1"
    [ ! -e "$ISSUE_STUB/calls" ] && echo "gh was not called"
}
expect 0 "gh was not called" "issue: no verdict: nobody is told" none '{"verdict":"no-verdict"}'
expect 1 "none of match, drift, no-verdict" "issue: a verdict it does not know fails" issue '{"verdict":"broken"}'

if [ "$failures" -ne 0 ]; then
    printf '\ndrift-test: %s case(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\ndrift-test: all cases passed\n'
