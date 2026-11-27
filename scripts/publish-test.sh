#!/bin/sh
# Tests of what can be tested of publishing without a registry, part of `devbox run ci`: the
# versions (scripts/version.sh) and the switch that keeps scripts/publish.sh from publishing.
set -eu
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# expect CODE PATTERN NAME COMMAND...: the command ends with CODE and its output matches PATTERN.
expect() {
    want=$1
    pattern=$2
    name=$3
    shift 3
    code=0
    "$@" > "$work/out" 2>&1 || code=$?
    if [ "$code" != "$want" ] || ! grep -Eq -- "$pattern" "$work/out"; then
        printf 'FAILED: %s: exit code %s (expected %s), output expected to match "%s":\n' "$name" "$code" "$want" "$pattern"
        sed 's/^/    /' "$work/out"
        failures=$((failures + 1))
    else
        printf 'passed: %s\n' "$name"
    fi
}

project=$(sh scripts/version.sh project)
base=${project%-SNAPSHOT}

expect 0 '^[0-9]+\.[0-9]+\.[0-9]+(-SNAPSHOT)?$' "version: the project's version is x.y.z or x.y.z-SNAPSHOT" sh scripts/version.sh project
expect 0 "^$base-dev\.[0-9]{14}\.g[0-9a-f]{7}\$" "version: a build of main is x.y.z-dev.<time>.g<commit>" sh scripts/version.sh dev
expect 0 '^sha-[0-9a-f]{7}$' "version: its image tag is sha-<commit>" sh scripts/version.sh candidate-tag
expect 1 "the tag has to be v$base|has the version without -SNAPSHOT" "version: a tag of another version releases nothing" sh scripts/version.sh release v999.0.0
expect 1 'usage' "version: a tag is required for a release" sh scripts/version.sh release
case $project in
    *-SNAPSHOT)
        expect 1 'has the version without -SNAPSHOT' "version: a -SNAPSHOT commit cannot be released" sh scripts/version.sh release "v$base"
        ;;
    *)
        expect 0 "^$base\$" "version: the tag of this commit's version releases it" sh scripts/version.sh release "v$base"
        ;;
esac

. scripts/ok-flow.sh
case $OK_FLOW in
    0)
        expect 0 'Nothing was published: publishing is CLOSED' "publish: closed, a candidate publishes nothing and ends well" \
            env -u GITHUB_STEP_SUMMARY sh scripts/publish.sh candidate
        expect 1 'publishing is CLOSED.*A tag cannot release' "publish: closed, a tag fails" \
            env -u GITHUB_STEP_SUMMARY sh scripts/publish.sh release
        ;;
    1)
        expect 1 'this runs in the publishing workflow only' "publish: open, and refused outside the workflow" \
            env -u GITHUB_ACTIONS -u GITHUB_STEP_SUMMARY sh scripts/publish.sh candidate
        expect 1 "only a push publishes" "publish: open, and refused for an event that is no push" \
            env GITHUB_ACTIONS=true GITHUB_EVENT_NAME=workflow_dispatch GITHUB_RUN_ATTEMPT=1 sh scripts/publish.sh candidate
        expect 1 "a re-run publishes nothing" "publish: open, and refused on a second attempt" \
            env GITHUB_ACTIONS=true GITHUB_EVENT_NAME=push GITHUB_RUN_ATTEMPT=2 sh scripts/publish.sh candidate
        ;;
    *)
        printf 'FAILED: OK_FLOW in scripts/ok-flow.sh is "%s", neither 0 nor 1\n' "$OK_FLOW"
        failures=$((failures + 1))
        ;;
esac
expect 1 'usage' "publish: a mode is required" sh scripts/publish.sh

if [ "$failures" -ne 0 ]; then
    printf '\npublish-test: %s case(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\npublish-test: all cases passed\n'
