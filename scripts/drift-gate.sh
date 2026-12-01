#!/bin/sh
# The publishing gate of "the mock is never wrong": nothing is published unless a scheduled
# comparison with SK's DEMO service (scripts/demo-drift.sh) has proved the fixtures this commit
# is built against, lately. It calls GitHub, never DEMO.
#
#   sh scripts/drift-gate.sh          the gate, as scripts/publish.sh calls it
#   sh scripts/drift-gate.sh --test   the same rules with made-up inputs, for scripts/drift-test.sh
#
# It PASSES (exit 0) only when all of this holds:
#
#   1. there is a newest verdict. The runs of the workflow demo-drift.yml are read, newest first:
#      those on main, started by its schedule or by hand, whose commit is a commit of main. A run
#      whose verdict file says `no-verdict` (DEMO did not answer) proves nothing and alarms
#      nobody: it is passed over. The first run that is anything else decides;
#   2. that run ended well, on its first attempt, and left a verdict file that can be read, about
#      the commit it ran from. A run that failed or was cancelled, a re-run, a run without the
#      file, a verdict `broken`: the probe did not work, and nothing older counts until it does;
#   3. the verdict is `match`;
#   4. it is at most 8 days old (the check runs weekly);
#   5. it is about what this commit has: the same git tree of the fixtures
#      (src/test/resources/demo) and the same git tree of the probe's own code
#      (src/test/groovy/ee/testgov/mobileidmock/demo: the cases, the comparison, the reduction);
#   6. no issue with the label `sk-drift` is open.
#
# Two ways of not passing, and scripts/publish.sh tells them apart by the exit code:
#
#   exit 10, "REFUSED"  one of the six does not hold. The gate worked and the answer is no
#   any other, "FAILED" the gate could not do its work: no token, GitHub did not answer, git has
#                       no origin/main. Nothing is known, and nothing is published either
#
# In a workflow: GH_TOKEN (the job's token, with `actions: read` and `issues: read`),
# GITHUB_REPOSITORY, and a checkout that has origin/main with its history.
#
# With --test, and only then, these variables take the place of what the gate would ask. Each
# of them can open the gate, so without --test a set variable whose name begins with DRIFT_ is
# a gate that FAILED: the live call takes nothing from them, and says so instead of passing.
#   DRIFT_VERDICTS_DIR   a directory of verdict files, newest first by name, instead of the runs
#   DRIFT_OPEN_ISSUES    the number of open sk-drift issues, instead of asking
#   DRIFT_FIXTURES_TREE  the tree of this commit's fixtures, instead of asking git
#   DRIFT_PROBE_TREE     the tree of this commit's probe, instead of asking git
#   DRIFT_NOW            the present, in seconds since 1970, instead of the clock
#   DRIFT_MAIN_REF       what counts as main, instead of origin/main
#   DRIFT_MAX_AGE_DAYS   the age a match may have, instead of 8 days
set -eu
cd "$(dirname "$0")/.."

workflow=demo-drift.yml
label=sk-drift
fixtures=src/test/resources/demo
probe=src/test/groovy/ee/testgov/mobileidmock/demo
max_age_days=8
main_ref=origin/main
# How many runs back the newest verdict is looked for. Weekly runs: older ones are past the age.
runs_back=10

# The gate worked, and the answer is no.
refuse() {
    printf 'drift-gate: REFUSED: %s\n' "$*" >&2
    exit 10
}

# The gate could not do its work.
fail() {
    printf 'drift-gate: FAILED: %s\n' "$*" >&2
    exit 1
}

case $# in
    0) test_inputs=0 ;;
    1) [ "$1" = --test ] || fail "usage: drift-gate.sh [--test]"
       test_inputs=1 ;;
    *) fail "usage: drift-gate.sh [--test]" ;;
esac
if [ "$test_inputs" = 1 ]; then
    max_age_days=${DRIFT_MAX_AGE_DAYS:-$max_age_days}
    main_ref=${DRIFT_MAIN_REF:-$main_ref}
    verdicts_dir=${DRIFT_VERDICTS_DIR:-}
    now=${DRIFT_NOW:-}
    here=${DRIFT_FIXTURES_TREE:-}
    probe_here=${DRIFT_PROBE_TREE:-}
    open_issues=${DRIFT_OPEN_ISSUES-ask}
else
    given=$(env | sed -n 's/^\(DRIFT_[A-Za-z0-9_]*\)=.*/\1/p' | tr '\n' ' ')
    [ -z "$given" ] || fail "the environment has ${given% }: the inputs of scripts/drift-test.sh, which the gate takes only when called with --test. Nothing is known about DEMO from them"
    verdicts_dir=
    now=
    here=
    probe_here=
    open_issues=ask
fi
case $max_age_days in
    '' | *[!0-9]*) fail "DRIFT_MAX_AGE_DAYS is '$max_age_days', not a number of days" ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# A file in the place of a verdict, for a run that cannot be used as proof.
unusable() {
    jq --null-input --arg why "$2" '{unusable: $why}' > "$1"
}

# One file per run, as $work/verdicts/<nn>.json, newest first by name: the run's verdict file,
# or the reason why the run cannot be used.
fetch_verdicts() {
    command -v gh > /dev/null || fail "gh is not on the PATH: run this through devbox"
    [ -n "${GH_TOKEN:-}" ] || fail "GH_TOKEN is not set: the runs of $workflow cannot be read"
    [ -n "${GITHUB_REPOSITORY:-}" ] || fail "GITHUB_REPOSITORY is not set"
    git rev-parse --quiet --verify "$main_ref^{commit}" > /dev/null \
        || fail "git has no $main_ref here: whether a run was a run of main cannot be told"
    gh run list --repo "$GITHUB_REPOSITORY" --workflow "$workflow" --branch main --status completed \
        --limit 30 --json databaseId,event,headBranch,headSha,createdAt,conclusion,attempt > "$work/runs.json" \
        || fail "the runs of $workflow could not be listed"
    # Only what the schedule or a person started on main: a run of a branch, or one a pull
    # request brought about, is no proof whatever it uploaded.
    jq --raw-output --argjson n "$runs_back" \
        '[.[] | select(.headBranch == "main" and (.event == "schedule" or .event == "workflow_dispatch"))]
         | sort_by(.createdAt) | reverse | .[:$n] | .[]
         | [.databaseId, .headSha, .createdAt, (.conclusion // "" | if . == "" then "none" else . end), (.attempt // 0)] | @tsv' \
        "$work/runs.json" > "$work/runs.tsv" || fail "the list of runs cannot be read"
    mkdir -p "$work/verdicts"
    index=0
    tab=$(printf '\t')
    while IFS=$tab read -r run sha created conclusion attempt; do
        # "main" is also what a run started on a tag of that name is called. A commit of main is
        # an ancestor of main; anything else was not made by merging and counts for nothing.
        if ! git merge-base --is-ancestor "$sha" "$main_ref" 2> /dev/null; then
            printf 'drift-gate: run %s ran from %s, which is no commit of main: it counts for nothing\n' "$run" "$sha"
            continue
        fi
        index=$((index + 1))
        file=$work/verdicts/$(printf '%02d' "$index").json
        if [ "$conclusion" != success ]; then
            unusable "$file" "run $run of $created ended with '$conclusion': the probe broke"
        elif [ "$attempt" != 1 ]; then
            unusable "$file" "run $run of $created is attempt $attempt: a re-run calls nothing and is no proof. Start a new run"
        elif ! gh run download "$run" --repo "$GITHUB_REPOSITORY" --name demo-verdict --dir "$work/run-$run" \
            < /dev/null > "$work/download.log" 2>&1 || [ ! -s "$work/run-$run/verdict.json" ]; then
            unusable "$file" "run $run of $created left no verdict file that could be fetched ($(tr '\n' ' ' < "$work/download.log" | cut -c 1-200))"
        elif [ "$(jq --raw-output 'if type == "object" then (.commit // "") else "" end' "$work/run-$run/verdict.json" 2> /dev/null)" != "$sha" ]; then
            unusable "$file" "the verdict file of run $run of $created is not about $sha, the commit the run ran from"
        else
            cp "$work/run-$run/verdict.json" "$file"
        fi
    done < "$work/runs.tsv"
}

if [ -n "$verdicts_dir" ]; then
    verdicts=$verdicts_dir
else
    fetch_verdicts
    verdicts=$work/verdicts
fi

# 1 and 2. The newest verdict, from a run that worked.
newest=
for file in "$verdicts"/*.json; do
    [ -f "$file" ] || continue
    name=$(basename "$file")
    verdict=$(jq --raw-output 'if type == "object" then (if .unusable then "unusable" else (.verdict // "") end) else "" end' "$file" 2> /dev/null) \
        || refuse "a verdict file cannot be read ($name): nothing older counts until a run leaves a verdict again"
    case $verdict in
        match | drift)
            newest=$file
            break
            ;;
        no-verdict) printf 'drift-gate: %s is no-verdict (DEMO did not answer): passed over\n' "$name" ;;
        unusable) refuse "$(jq --raw-output '.unusable' "$file"). Nothing older counts until a run leaves a verdict again" ;;
        broken) refuse "the newest verdict is 'broken': the probe did not work ($(jq --raw-output '.reason // "no reason given"' "$file")). Nothing older counts until a run leaves a verdict again" ;;
        *) refuse "a verdict file has the verdict '$verdict', which is none of match, drift, no-verdict, broken ($name)" ;;
    esac
done
[ -n "$newest" ] || refuse "no run of $workflow on main has left a verdict: DEMO was never compared with these fixtures, or not lately"

checked=$(jq --raw-output '.checkedAt // ""' "$newest")
tree=$(jq --raw-output '.fixturesTree // ""' "$newest")
probe_tree=$(jq --raw-output '.probeTree // ""' "$newest")
version=$(jq --raw-output '.demoVersion // "unknown"' "$newest")
printf 'drift-gate: the newest verdict: %s, checked %s, fixtures %s, probe %s, DEMO "%s"\n' "$verdict" "$checked" "$tree" "$probe_tree" "$version"

# 3. It is a match.
[ "$verdict" = match ] || refuse "the newest verdict is '$verdict': DEMO answers differently from the fixtures ($(jq --compact-output '.drift // []' "$newest"))"

# 4. It is fresh.
checked_seconds=$(jq --raw-output '.checkedAt | fromdateiso8601' "$newest" 2> /dev/null) \
    || refuse "the verdict's time '$checked' is not a UTC time like 2026-01-31T04:17:00Z"
[ -n "$now" ] || now=$(date -u +%s)
age=$((now - checked_seconds))
[ "$age" -ge -300 ] || refuse "the verdict's time $checked is in the future"
[ "$age" -le $((max_age_days * 86400)) ] \
    || refuse "the newest match is $((age / 86400)) days old, more than $max_age_days: the scheduled check has not proved anything lately (is the schedule still on?)"

# 5. It is about these fixtures, compared by this probe.
[ -n "$here" ] || here=$(git rev-parse "HEAD:$fixtures") \
    || fail "the tree of $fixtures cannot be read from git"
[ "$tree" = "$here" ] \
    || refuse "the verdict is about the fixtures $tree, this commit has $here: the fixtures changed since DEMO was compared. The next scheduled run, or one started by hand, proves them"
[ -n "$probe_here" ] || probe_here=$(git rev-parse "HEAD:$probe") \
    || fail "the tree of $probe cannot be read from git"
[ "$probe_tree" = "$probe_here" ] \
    || refuse "the verdict was reached by the probe $probe_tree, this commit has $probe_here: the code that compares changed since DEMO was compared ($probe). The next scheduled run, or one started by hand, proves it"

# 6. Nobody is looking at a drift.
if [ "$open_issues" = ask ]; then
    open_issues=$(gh issue list --repo "$GITHUB_REPOSITORY" --label "$label" --state open --limit 5 --json number --jq length) \
        || fail "the issues labelled $label could not be listed"
fi
case $open_issues in
    0) ;;
    '' | *[!0-9]*) fail "the number of open $label issues is '$open_issues', not a number" ;;
    *) refuse "$open_issues issue(s) labelled $label are open: a drift is being looked at, and a person closes it" ;;
esac

printf 'drift-gate: PASSED: DEMO matched these fixtures %s hours ago and no %s issue is open\n' "$((age / 3600))" "$label"
