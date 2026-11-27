#!/bin/sh
# Tells people about a verdict of the scheduled DEMO check, through the one issue labelled
# `sk-drift` (.github/workflows/demo-drift.yml, the job with `issues: write`).
#
#   sh scripts/drift-issue.sh DIR      DIR holds verdict.json and report.txt
#
#   drift        opens the issue with the report, or adds the report to the open one as a comment
#   match        adds a line to the open issue, if there is one; never closes it
#   no-verdict   does nothing
#
# One differing run is enough: the report says what differs and a person decides whether DEMO
# changed or gave one odd answer. Publishing stays closed while the issue is open
# (scripts/drift-gate.sh), so closing it is a decision, and it is a person's.
#
# Needs gh, GH_TOKEN and GITHUB_REPOSITORY.
set -eu
cd "$(dirname "$0")/.."

label=sk-drift
title="SK's DEMO answers differently from the fixtures"

fail() {
    printf 'drift-issue: %s\n' "$*" >&2
    exit 1
}

[ $# -eq 1 ] || fail "usage: drift-issue.sh DIR"
dir=$1
[ -s "$dir/verdict.json" ] || fail "no $dir/verdict.json"
[ -n "${GITHUB_REPOSITORY:-}" ] || fail "GITHUB_REPOSITORY is not set"

verdict=$(jq --raw-output '.verdict' "$dir/verdict.json")
checked=$(jq --raw-output '.checkedAt' "$dir/verdict.json")
run_url="${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY/actions/runs/${GITHUB_RUN_ID:-}"

if [ "$verdict" = no-verdict ]; then
    printf 'drift-issue: no verdict: nothing to tell\n'
    exit 0
fi

issue=$(gh issue list --repo "$GITHUB_REPOSITORY" --label "$label" --state open --limit 1 --json number --jq '.[0].number // empty')
body=$(mktemp)
trap 'rm -f "$body"' EXIT

case $verdict in
    match)
        if [ -z "$issue" ]; then
            printf 'drift-issue: match, and no %s issue is open: nothing to tell\n' "$label"
            exit 0
        fi
        {
            printf 'The scheduled check of %s matched the fixtures again ([run](%s)).\n\n' "$checked" "$run_url"
            printf 'This issue stays open, and publishing closed, until a person has looked at the difference above and closes it.\n'
        } > "$body"
        gh issue comment "$issue" --repo "$GITHUB_REPOSITORY" --body-file "$body"
        ;;
    drift)
        # shellcheck disable=SC2016 # the backticks are Markdown's, nothing is to expand
        {
            printf 'The scheduled comparison of SK'\''s DEMO service with the fixtures found a difference ([run](%s)).\n\n' "$run_url"
            printf '| | |\n|---|---|\n'
            printf '| Checked | %s |\n' "$checked"
            printf '| Commit | %s |\n' "$(jq --raw-output '.commit' "$dir/verdict.json")"
            printf '| Fixtures (tree of `src/test/resources/demo`) | %s |\n' "$(jq --raw-output '.fixturesTree' "$dir/verdict.json")"
            printf '| DEMO | %s |\n' "$(jq --raw-output '.demoVersion // "unknown"' "$dir/verdict.json")"
            printf '| Cases that differ | %s |\n\n' "$(jq --raw-output '.drift | join(", ")' "$dir/verdict.json")"
            printf 'The report (`build/reports/demo-sync.txt`):\n\n```text\n'
            # GitHub takes 65536 characters; the artifact of the run has the whole report.
            head -c 50000 "$dir/report.txt" 2> /dev/null || printf 'no report file\n'
            printf '\n```\n\n'
            printf 'Nothing is published while this issue is open. What to do is in `docs/pipeline.md`, "When DEMO drifts".\n'
        } > "$body"
        if [ -z "$issue" ]; then
            gh label create "$label" --repo "$GITHUB_REPOSITORY" --force --color B60205 \
                --description "SK's DEMO differs from the fixtures: publishing is closed"
            gh issue create --repo "$GITHUB_REPOSITORY" --title "$title" --label "$label" --body-file "$body"
        else
            gh issue comment "$issue" --repo "$GITHUB_REPOSITORY" --body-file "$body"
        fi
        ;;
    *) fail "the verdict is '$verdict', which is none of match, drift, no-verdict" ;;
esac
