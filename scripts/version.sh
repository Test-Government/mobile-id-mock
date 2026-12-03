#!/bin/sh
# The one reader of the project's version, for the chart's gate (scripts/chart.sh) and for
# publishing (scripts/publish.sh). docs/releasing.md has the rules in words.
#
#   sh scripts/version.sh project   the version in build.gradle.kts: x.y.z-SNAPSHOT, always.
#                                   Fails on any other form
#   sh scripts/version.sh next      the version the next release gets: the lowest x.y.n with
#                                   n >= z that is not taken. x.y and z are the file's; what is
#                                   taken is read from standard input, one version per line, as
#                                   x.y.n or vx.y.n (lines of any other form take nothing).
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

# How many patch numbers above the file's z are tried. A minor version that has used them all
# is raised in the file.
span=1000

case ${1:-} in
    project)
        project
        ;;
    next)
        version=$(project)
        base=${version%-SNAPSHOT}
        line=${base%.*}
        patch=${base##*.}
        taken=$(cat)
        last=$((patch + span))
        while [ "$patch" -lt "$last" ]; do
            if ! printf '%s\n' "$taken" | grep -Fqx -e "$line.$patch" -e "v$line.$patch"; then
                printf '%s.%s\n' "$line" "$patch"
                exit 0
            fi
            patch=$((patch + 1))
        done
        fail "every version from $base to $line.$((last - 1)) is taken: raise the version in build.gradle.kts and Chart.yaml (docs/releasing.md)"
        ;;
    *)
        fail "usage: version.sh project | next < TAKEN"
        ;;
esac
