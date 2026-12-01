#!/bin/sh
# The one reader of the project's version, for the chart's gate (scripts/chart.sh) and for
# publishing (scripts/publish.sh). docs/releasing.md has the rules in words.
#
#   sh scripts/version.sh project        the version in build.gradle.kts: x.y.z-SNAPSHOT between
#                                        releases, x.y.z in the commit that is released.
#                                        Fails on any other form
#   sh scripts/version.sh dev            the version of a build of main that is no release:
#                                        x.y.z-dev.<commit time, UTC>.g<7 digits of the commit>. By SemVer it
#                                        is below x.y.z, and a later commit is above an earlier one
#   sh scripts/version.sh candidate-tag  the image tag of that build: sha-<7 digits of the commit>
#   sh scripts/version.sh release TAG    the version a tag releases: TAG has to be v + the
#                                        project's version, and that version x.y.z without a suffix
set -eu
cd "$(dirname "$0")/.."

fail() {
    printf 'version: %s\n' "$*" >&2
    exit 1
}

project() {
    version=$(sed -n 's/^version = "\(.*\)"$/\1/p' build.gradle.kts)
    [ -n "$version" ] || fail "no line 'version = \"…\"' in build.gradle.kts"
    printf '%s\n' "$version" | grep -Eqx '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-SNAPSHOT)?' \
        || fail "the version '$version' in build.gradle.kts is neither x.y.z nor x.y.z-SNAPSHOT"
    printf '%s\n' "$version"
}

# The first 7 digits of the commit, always 7: `git rev-parse --short=7` gives more of them when
# 7 are not unique in the repository, and a tag or a chart version of another length would be
# one the other scripts do not look for.
short() {
    full=$(git rev-parse HEAD)
    printf '%s\n' "$full" | cut -c 1-7
}

case ${1:-} in
    project)
        project
        ;;
    dev)
        version=$(project)
        # The commit's own time, so that the same commit always gets the same version.
        stamp=$(TZ=UTC git show --no-patch --date=format-local:%Y%m%d%H%M%S --format=%cd HEAD)
        printf '%s-dev.%s.g%s\n' "${version%-SNAPSHOT}" "$stamp" "$(short)"
        ;;
    candidate-tag)
        printf 'sha-%s\n' "$(short)"
        ;;
    release)
        [ $# -eq 2 ] || fail "usage: version.sh release TAG"
        version=$(project)
        case $version in
            *-SNAPSHOT) fail "the tag $2 is on a commit whose version is $version: a release commit has the version without -SNAPSHOT (docs/releasing.md)" ;;
        esac
        [ "$2" = "v$version" ] || fail "the tag is $2, the version in build.gradle.kts is $version: the tag has to be v$version"
        printf '%s\n' "$version"
        ;;
    *)
        fail "usage: version.sh project | dev | candidate-tag | release TAG"
        ;;
esac
