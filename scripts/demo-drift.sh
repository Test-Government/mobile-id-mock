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
# when the probe broke before it had an outcome.
#
# It refuses to run anywhere but in that workflow. AGENTS.md: nobody calls DEMO from a build, a
# script or a session.
set -eu
cd "$(dirname "$0")/.."

case ${GITHUB_ACTIONS:-}:${GITHUB_EVENT_NAME:-} in
    true:schedule | true:workflow_dispatch) ;;
    *)
        printf 'demo-drift: refused: this calls SK'\''s DEMO service and runs only in the scheduled workflow.\n' >&2
        exit 1
        ;;
esac

out=build/demo-drift
rm -rf "$out" build/reports/demo-sync.json build/reports/demo-sync.txt
gradle_exit=0
./gradlew demoSync || gradle_exit=$?
sh scripts/drift-verdict.sh build/reports/demo-sync.json "$gradle_exit" "$out"
cp build/reports/demo-sync.txt "$out/report.txt"
