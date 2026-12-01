#!/bin/sh
# The scheduled comparison of SK's DEMO service with the fixtures: the one place outside a
# person's own command line that calls DEMO (.github/workflows/demo-drift.yml, weekly).
#
# It runs `./gradlew demoSync` once: the core cases, at most 20 requests, one at a time. No retry:
# DEMO is shared, and a run without an answer is "no verdict", not a reason to ask again. Then it
# writes build/demo-drift/verdict.json (scripts/drift-verdict.sh) and puts the report beside it.
#
# It exits 0 for match, drift and no-verdict alike: what follows from a verdict is the gate's and
# the issue's business (scripts/drift-gate.sh, scripts/drift-issue.sh), not a red run. It exits 1
# when the probe broke; the verdict file then says `broken`, and the gate refuses it.
#
# It refuses to run anywhere but in that workflow, and there it calls DEMO only:
#   - in Test-Government/mobile-id-mock: a fork has the same workflow file and the same schedule;
#   - on main, started by the schedule or by a person;
#   - on the first attempt of a run: "Re-run jobs" must not call DEMO a second time. A person
#     who wants another comparison starts a new run, which is a decision and is counted as one.
# AGENTS.md: nobody calls DEMO from a build, a script or a session.
set -eu
cd "$(dirname "$0")/.."

refuse() {
    printf 'demo-drift: refused: %s. This calls SK'\''s DEMO service and runs only in the scheduled workflow.\n' "$*" >&2
    exit 1
}

[ "${GITHUB_ACTIONS:-}" = true ] || refuse "not in a workflow"
case ${GITHUB_EVENT_NAME:-} in
    schedule | workflow_dispatch) ;;
    *) refuse "the event is '${GITHUB_EVENT_NAME:-}', neither the schedule nor a person's start" ;;
esac
# GitHub writes the name as its owner did; the comparison is not to depend on that.
[ "$(printf '%s' "${GITHUB_REPOSITORY:-}" | tr '[:upper:]' '[:lower:]')" = test-government/mobile-id-mock ] \
    || refuse "the repository is '${GITHUB_REPOSITORY:-}', not Test-Government/mobile-id-mock"
[ "${GITHUB_REF:-}" = refs/heads/main ] || refuse "the ref is '${GITHUB_REF:-}', not main"
[ "${GITHUB_RUN_ATTEMPT:-}" = 1 ] || refuse "this is attempt ${GITHUB_RUN_ATTEMPT:-?} of the run, and a re-run asks DEMO nothing: start a new run"

out=build/demo-drift
rm -rf "$out" build/reports/demo-sync.json build/reports/demo-sync.txt
gradle_exit=0
# DEMO_SYNC_IN_CI: the probe refuses to run on a CI machine without it (demo/DemoGuard).
DEMO_SYNC_IN_CI=demo-drift ./gradlew demoSync || gradle_exit=$?
verdict_exit=0
sh scripts/drift-verdict.sh build/reports/demo-sync.json "$gradle_exit" "$out" || verdict_exit=$?
if [ -f build/reports/demo-sync.txt ]; then
    cp build/reports/demo-sync.txt "$out/report.txt"
else
    printf 'no report: the probe did not get as far as writing one (exit code %s)\n' "$gradle_exit" > "$out/report.txt"
fi
exit "$verdict_exit"
