#!/bin/sh
# The publishing gate of "the mock is never wrong": nothing is published unless a scheduled
# comparison with SK's DEMO service (scripts/demo-drift.sh) has proved the fixtures this commit
# is built against, lately. It calls GitHub, never DEMO.
#
#   sh scripts/drift-gate.sh
#
# It exits 0 only when all of this holds, and says which part does not:
#
#   1. there is a newest verdict: the latest run of the workflow demo-drift.yml on main, started
#      by its schedule or by hand, that ended with `match` or `drift`. A run that ended with
#      `no-verdict`, or without a verdict file, proves nothing and alarms nobody: it is passed over;
#   2. that verdict is `match`;
#   3. it is at most DRIFT_MAX_AGE_DAYS old (default 8: the check runs weekly);
#   4. it is about the fixtures of this commit: the same git tree of src/test/resources/demo;
#   5. no issue with the label `sk-drift` is open.
#
# Anything else is a refusal, also what the script cannot find out: no run, no token, an answer
# it cannot read.
#
# In a workflow: GH_TOKEN (the job's token, with `actions: read` and `issues: read`) and
# GITHUB_REPOSITORY. For scripts/drift-test.sh, which has no network:
#   DRIFT_VERDICTS_DIR   a directory of verdict files, newest first by name, instead of the runs
#   DRIFT_OPEN_ISSUES    the number of open sk-drift issues, instead of asking
#   DRIFT_FIXTURES_TREE  the tree of this commit's fixtures, instead of asking git
#   DRIFT_NOW            the present, in seconds since 1970, instead of the clock
set -eu
cd "$(dirname "$0")/.."

workflow=demo-drift.yml
label=sk-drift
max_age_days=${DRIFT_MAX_AGE_DAYS:-8}
# How many runs back the newest verdict is looked for. Weekly runs: older ones are past the age.
runs_back=10

refuse() {
    printf 'drift-gate: REFUSED: %s\n' "$*" >&2
    exit 1
}

case $max_age_days in
    '' | *[!0-9]*) refuse "DRIFT_MAX_AGE_DAYS is '$max_age_days', not a number of days" ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The verdict files of the last runs, as $work/verdicts/<nn>.json, newest first by name.
fetch_verdicts() {
    command -v gh > /dev/null || refuse "gh is not on the PATH: run this through devbox"
    [ -n "${GH_TOKEN:-}" ] || refuse "GH_TOKEN is not set: the runs of $workflow cannot be read"
    [ -n "${GITHUB_REPOSITORY:-}" ] || refuse "GITHUB_REPOSITORY is not set"
    gh run list --repo "$GITHUB_REPOSITORY" --workflow "$workflow" --branch main --status completed \
        --limit 30 --json databaseId,event,headBranch,createdAt > "$work/runs.json" \
        || refuse "the runs of $workflow could not be listed"
    # Only what the schedule or a person started on main: a run of a branch, or one a pull
    # request brought about, is no proof whatever it uploaded.
    jq --raw-output --argjson n "$runs_back" \
        '[.[] | select(.headBranch == "main" and (.event == "schedule" or .event == "workflow_dispatch"))]
         | sort_by(.createdAt) | reverse | .[:$n] | .[].databaseId' "$work/runs.json" > "$work/run-ids"
    mkdir -p "$work/verdicts"
    index=0
    while IFS= read -r run; do
        index=$((index + 1))
        if gh run download "$run" --repo "$GITHUB_REPOSITORY" --name demo-verdict --dir "$work/run-$run" \
            > /dev/null 2>&1 && [ -s "$work/run-$run/verdict.json" ]; then
            cp "$work/run-$run/verdict.json" "$work/verdicts/$(printf '%02d' "$index").json"
        else
            printf 'drift-gate: run %s left no verdict file: passed over\n' "$run"
        fi
    done < "$work/run-ids"
}

if [ -n "${DRIFT_VERDICTS_DIR:-}" ]; then
    verdicts=$DRIFT_VERDICTS_DIR
else
    fetch_verdicts
    verdicts=$work/verdicts
fi

# 1. The newest verdict.
newest=
for file in "$verdicts"/*.json; do
    [ -f "$file" ] || continue
    verdict=$(jq --raw-output 'if type == "object" then (.verdict // "") else "" end' "$file" 2> /dev/null) \
        || refuse "a verdict file cannot be read: $(basename "$file")"
    case $verdict in
        match | drift)
            newest=$file
            break
            ;;
        no-verdict) printf 'drift-gate: %s is no-verdict (DEMO did not answer): passed over\n' "$(basename "$file")" ;;
        *) refuse "a verdict file has the verdict '$verdict', which is none of match, drift, no-verdict: $(basename "$file")" ;;
    esac
done
[ -n "$newest" ] || refuse "no run of $workflow on main has left a verdict: DEMO was never compared with these fixtures, or not lately"

checked=$(jq --raw-output '.checkedAt // ""' "$newest")
tree=$(jq --raw-output '.fixturesTree // ""' "$newest")
version=$(jq --raw-output '.demoVersion // "unknown"' "$newest")
printf 'drift-gate: the newest verdict: %s, checked %s, fixtures %s, DEMO "%s"\n' "$verdict" "$checked" "$tree" "$version"

# 2. It is a match.
[ "$verdict" = match ] || refuse "the newest verdict is '$verdict': DEMO answers differently from the fixtures ($(jq --compact-output '.drift // []' "$newest"))"

# 3. It is fresh.
checked_seconds=$(jq --raw-output '.checkedAt | fromdateiso8601' "$newest" 2> /dev/null) \
    || refuse "the verdict's time '$checked' is not a UTC time like 2026-01-31T04:17:00Z"
now=${DRIFT_NOW:-$(date -u +%s)}
age=$((now - checked_seconds))
[ "$age" -ge -300 ] || refuse "the verdict's time $checked is in the future"
[ "$age" -le $((max_age_days * 86400)) ] \
    || refuse "the newest match is $((age / 86400)) days old, more than $max_age_days: the scheduled check has not proved anything lately (is the schedule still on?)"

# 4. It is about these fixtures.
here=${DRIFT_FIXTURES_TREE:-$(git rev-parse 'HEAD:src/test/resources/demo')} \
    || refuse "the tree of src/test/resources/demo cannot be read from git"
[ "$tree" = "$here" ] \
    || refuse "the verdict is about the fixtures $tree, this commit has $here: the fixtures changed since DEMO was compared. The next scheduled run, or one started by hand, proves them"

# 5. Nobody is looking at a drift.
if [ -n "${DRIFT_OPEN_ISSUES+set}" ]; then
    open_issues=$DRIFT_OPEN_ISSUES
else
    open_issues=$(gh issue list --repo "$GITHUB_REPOSITORY" --label "$label" --state open --limit 5 --json number --jq length) \
        || refuse "the issues labelled $label could not be listed"
fi
case $open_issues in
    0) ;;
    '' | *[!0-9]*) refuse "the number of open $label issues is '$open_issues', not a number" ;;
    *) refuse "$open_issues issue(s) labelled $label are open: a drift is being looked at, and a person closes it" ;;
esac

printf 'drift-gate: PASSED: DEMO matched these fixtures %s hours ago and no %s issue is open\n' "$((age / 3600))" "$label"
