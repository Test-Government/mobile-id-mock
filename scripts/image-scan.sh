#!/bin/sh
# The scan of a built image for known vulnerabilities, with Grype (devbox.json).
#
#   sh scripts/image-scan.sh IMAGE [PLATFORM]
#                                      scan: docker:<name> for an image in the Docker daemon,
#                                      registry:<name> for one in a registry. PLATFORM (linux/amd64,
#                                      linux/arm64) picks one image of a multi-platform one; without
#                                      it Grype takes the one of the machine it runs on
#   sh scripts/image-scan.sh --check   only check the list of accepted findings, e2e/grype.yaml
#
# The threshold: a finding of severity High or Critical for which a fix is published fails the
# scan. A finding without a fix does not: nothing can be done about it but wait, and it is
# printed. Accepted findings are in e2e/grype.yaml, each with a date and a reason; the format is
# described there. The scan downloads Grype's vulnerability database.
set -eu
cd "$(dirname "$0")/.."

accepted=e2e/grype.yaml
fail_on=high

fail() {
    printf 'image-scan: %s\n' "$*" >&2
    exit 1
}

# Every entry of the ignore list has, on the line above it, "# until YYYY-MM-DD: reason", and the
# date has not passed.
check_accepted() {
    [ -f "$accepted" ] || fail "$accepted is missing"
    today=$(date -u +%Y-%m-%d)
    awk -v today="$today" -v file="$accepted" '
        /^ignore:/ { in_list = 1; previous = $0; next }
        in_list && /^  - / {
            if (previous !~ /^  # until [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]: ./) {
                printf "%s:%d: the entry has no \"# until YYYY-MM-DD: reason\" line above it\n", file, NR
                bad = 1
            } else {
                until = substr(previous, 11, 10)
                if (until < today) {
                    printf "%s:%d: accepted until %s, which has passed: remove the entry or look at it again\n", file, NR, until
                    bad = 1
                }
                entries++
            }
        }
        { previous = $0 }
        END {
            if (!in_list) { printf "%s: no ignore list\n", file; bad = 1 }
            if (bad) exit 1
            printf "%d accepted finding(s), none past its date\n", entries
        }
    ' "$accepted" || fail "the list of accepted findings is not in order"
}

case $# in
    1 | 2) ;;
    *) fail "usage: image-scan.sh IMAGE [PLATFORM] | --check" ;;
esac
check_accepted
[ "$1" = --check ] && exit 0

command -v grype > /dev/null || fail "grype is not on the PATH: run this through devbox"
what=$1
if [ $# -eq 2 ]; then
    what="$1 ($2)"
    set -- "$1" --platform "$2"
fi
printf 'image-scan: %s, failing on %s and above with a fix\n' "$what" "$fail_on"
grype "$@" --config "$accepted" --only-fixed --fail-on "$fail_on" \
    || fail "$what has a finding of severity $fail_on or above with a published fix (or the scan itself failed: see above)"
# The whole picture, for the log: what has no fix yet is listed here and does not fail.
printf '\nimage-scan: findings without a fix, for information\n'
grype "$@" --config "$accepted" --only-notfixed || true
