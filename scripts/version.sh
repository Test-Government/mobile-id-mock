#!/bin/sh
# The one reader of the project's version, for the chart's gate (scripts/chart.sh) and for
# publishing (scripts/publish.sh). docs/releasing.md has the rules in words.
#
#   sh scripts/version.sh project   the version in build.gradle.kts: x.y.z-SNAPSHOT, always.
#                                   Fails on any other form
#   sh scripts/version.sh next      the version the next release gets: x.y.n, where x.y is the
#                                   file's and n is the file's z or one more than the highest
#                                   patch number taken in x.y, whichever is higher. What is
#                                   taken is read from standard input, one name per line, as
#                                   x.y.n or vx.y.n. A line of any other form takes nothing: a
#                                   pre-release, a build named by its commit, another x.y. The
#                                   numbers are compared as numbers, and a number below the
#                                   highest that is not taken stays unused.
#                                   It asks nobody: scripts/publish.sh finds out what is taken
set -eu
cd "$(dirname "$0")/.."

fail() {
    printf 'version: %s\n' "$*" >&2
    exit 1
}

project() {
    version=$(sed -n 's/^version = "\(.*\)"$/\1/p' build.gradle.kts)
    [ -n "$version" ] || fail "no line 'version = \"…\"' in build.gradle.kts"
    printf '%s\n' "$version" | grep -Eqx '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-SNAPSHOT' \
        || fail "the version '$version' in build.gradle.kts is not x.y.z-SNAPSHOT: the files never carry a release's version, the workflow gives a release its number (docs/releasing.md)"
    printf '%s\n' "$version"
}

case ${1:-} in
    project)
        project
        ;;
    next)
        version=$(project)
        base=${version%-SNAPSHOT}
        line=${base%.*}
        patch=${base##*.}
        # The highest patch number taken in this x.y, -1 when there is none. One of more digits
        # than a shell and an awk count with exactly is no number to add one to.
        highest=$(awk -v line="$line" '
            BEGIN { highest = -1 }
            {
                name = $0
                sub(/^v/, "", name)
                if (substr(name, 1, length(line) + 1) != line ".") next
                n = substr(name, length(line) + 2)
                if (n !~ /^(0|[1-9][0-9]*)$/) next
                if (length(n) > 9) { long = $0; exit }
                if (n + 0 > highest) highest = n + 0
            }
            END { if (long != "") print "long " long; else print highest }
        ')
        case $highest in
            long*) fail "the taken version '${highest#long }' has a patch number of more than 9 digits: a person looks at what made it" ;;
        esac
        if [ "$highest" -ge "$patch" ]; then
            patch=$((highest + 1))
        fi
        printf '%s.%s\n' "$line" "$patch"
        ;;
    *)
        fail "usage: version.sh project | next < TAKEN"
        ;;
esac
