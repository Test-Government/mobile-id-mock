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
# What DEMO answered is text from outside, and so is the verdict file, which a job that ran the
# probe wrote. Neither can write Markdown into the issue:
#   - a value of the verdict file is cut to 200 characters, every character but letters, digits,
#     space and . , : / _ + ( ) = - becomes "?", and it stands in a code span;
#   - the report stands in a code block whose fence is longer than any run of backticks in the
#     report, so that nothing in it closes the block. Control characters are dropped.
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

# value JQ-FILTER: a value of the verdict file as text that is safe inside a code span.
value() {
    jq --raw-output "$1" "$dir/verdict.json" | LC_ALL=C tr '\n' ' ' | LC_ALL=C tr -c 'A-Za-z0-9 .,:/_+()=-' '?' \
        | cut -c 1-200 | sed -e 's/ *$//' -e 's/^$/-/'
}

verdict=$(jq --raw-output '.verdict' "$dir/verdict.json")
checked=$(value '.checkedAt // "unknown"')
run_url="${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY/actions/runs/${GITHUB_RUN_ID:-}"

if [ "$verdict" = no-verdict ]; then
    printf 'drift-issue: no verdict: nothing to tell\n'
    exit 0
fi

issue=$(gh issue list --repo "$GITHUB_REPOSITORY" --label "$label" --state open --limit 1 --json number --jq '.[0].number // empty')
body=$(mktemp)
report=$(mktemp)
trap 'rm -f "$body" "$report"' EXIT

case $verdict in
    match)
        if [ -z "$issue" ]; then
            printf 'drift-issue: match, and no %s issue is open: nothing to tell\n' "$label"
            exit 0
        fi
        # shellcheck disable=SC2016 # the backticks are Markdown's, nothing is to expand
        {
            printf 'The scheduled check of `%s` matched the fixtures again ([run](%s)).\n\n' "$checked" "$run_url"
            printf 'This issue stays open, and publishing closed, until a person has looked at the difference above and closes it.\n'
        } > "$body"
        gh issue comment "$issue" --repo "$GITHUB_REPOSITORY" --body-file "$body"
        ;;
    drift)
        # GitHub takes 65536 characters; the artifact of the run has the whole report.
        if [ -f "$dir/report.txt" ]; then
            head -c 50000 "$dir/report.txt" | LC_ALL=C tr -d '\000-\010\013-\037\177' > "$report"
        else
            printf 'no report file\n' > "$report"
        fi
        # The fence: one backtick more than the longest run of them in the report, three at least.
        # A report with a run longer than 60 is no report of the probe's: its backticks are
        # replaced, so that the fence stays short and the issue is opened all the same.
        longest=$(LC_ALL=C tr -c '`' '\n' < "$report" | awk '{ if (length($0) > n) n = length($0) } END { print n + 0 }')
        if [ "$longest" -gt 60 ]; then
            LC_ALL=C tr '`' "'" < "$report" > "$report.plain"
            mv "$report.plain" "$report"
            longest=0
        fi
        [ "$longest" -ge 3 ] || longest=2
        fence=$(awk -v n="$((longest + 1))" 'BEGIN { while (n-- > 0) printf "`" }')
        # shellcheck disable=SC2016 # the backticks are Markdown's, nothing is to expand
        {
            printf 'The scheduled comparison of SK'\''s DEMO service with the fixtures found a difference ([run](%s)).\n\n' "$run_url"
            printf '| | |\n|---|---|\n'
            printf '| Checked | `%s` |\n' "$checked"
            printf '| Commit | `%s` |\n' "$(value '.commit // "unknown"')"
            printf '| Fixtures (tree of `src/test/resources/demo`) | `%s` |\n' "$(value '.fixturesTree // "unknown"')"
            printf '| DEMO | `%s` |\n' "$(value '.demoVersion // "unknown"')"
            printf '| Cases that differ | `%s` |\n\n' "$(value '(.drift // []) | join(", ")')"
            printf 'The report (`build/reports/demo-sync.txt`):\n\n%stext\n' "$fence"
            cat "$report"
            printf '\n%s\n\n' "$fence"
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
