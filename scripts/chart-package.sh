#!/bin/sh
# Packages helm/mobile-id-mock for publishing: under the version of the release and with the
# image it was built with as the default, by digest. The chart in the repository is not touched.
#
#   sh scripts/chart-package.sh VERSION DIGEST COMMIT OUT_DIR
#
#   VERSION   the chart's version and appVersion: x.y.z, the release's. The default image tag
#             is v + appVersion, as the chart has it: chart x.y.z runs image vx.y.z
#   DIGEST    sha256:… of the image: the default of image.digest, so that the chart runs these
#             bytes whatever the tag points to, and before the tag exists
#   COMMIT    the commit the image was built from, 40 hexadecimal digits: the annotation
#             org.opencontainers.image.revision in the package's Chart.yaml, the name of the
#             image's label. No git tag names a release: this is how a chart names its commit
#             (`helm show chart`)
#
# Writes OUT_DIR/mobile-id-mock-VERSION.tgz and checks that its defaults render that image and
# that its Chart.yaml names that commit.
# scripts/chart.sh runs it with a made-up release; scripts/publish.sh with a real one.
set -eu
cd "$(dirname "$0")/.."

chart=helm/mobile-id-mock

fail() {
    printf 'chart-package: %s\n' "$*" >&2
    exit 1
}

[ $# -eq 4 ] || fail "usage: chart-package.sh VERSION DIGEST COMMIT OUT_DIR"
version=$1
digest=$2
commit=$3
out=$4

printf '%s\n' "$digest" | grep -Eqx 'sha256:[a-f0-9]{64}' || fail "'$digest' is not a digest (sha256: and 64 hexadecimal digits)"
printf '%s\n' "$version" | grep -Eqx '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' \
    || fail "'$version' is not a release version x.y.z: nothing is published under another"
printf '%s\n' "$commit" | grep -Eqx '[a-f0-9]{40}' || fail "'$commit' is not a commit (40 hexadecimal digits)"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/charts"
cp -R "$chart" "$work/charts/mobile-id-mock"
copy=$work/charts/mobile-id-mock

# The default of image.digest: the first such line of values.yaml, two spaces deep, which is
# that of the top-level `image`. The render below fails if that ever changes.
awk -v digest="$digest" '
    !done && /^  digest: ""$/ { $0 = "  digest: \"" digest "\""; done = 1 }
    { print }
    END { if (!done) exit 1 }
' "$chart/values.yaml" > "$copy/values.yaml" || fail "values.yaml has no empty image.digest to fill in"

# Chart.yaml: the version of this release, and its commit. The README's first line and values
# table follow the version. The chart in the repository has no annotations: one that it got
# would need this to merge into it, and the line below says so instead of writing a second key.
if grep -q '^annotations:' "$chart/Chart.yaml"; then
    fail "Chart.yaml has annotations of its own: add the commit to them here instead of appending a second 'annotations:'"
fi
{
    sed -e "s/^version: .*/version: $version/" -e "s/^appVersion: .*/appVersion: \"$version\"/" "$chart/Chart.yaml"
    # Quoted: a commit of digits alone, or one like 1e5…, is otherwise read as a number.
    printf 'annotations:\n  org.opencontainers.image.revision: "%s"\n' "$commit"
} > "$copy/Chart.yaml"
helm-docs --chart-search-root "$work/charts" --log-level warning

mkdir -p "$out"
helm package "$copy" --destination "$out" > /dev/null
package=$out/mobile-id-mock-$version.tgz
[ -f "$package" ] || fail "helm package did not write $package"

expected="ghcr.io/test-government/mobile-id-mock:v$version@$digest"
rendered=$(helm template check "$package" --set pki.baseUrl=http://pki.example.invalid:8082 --show-only templates/deployment.yaml \
    | sed -n 's/^ *image: //p')
[ "$rendered" = "$expected" ] || fail "the package's defaults run '$rendered', not '$expected'"
# As a consumer reads it: `helm show chart` prints the package's Chart.yaml, written anew, with
# quotes around the commit only where YAML needs them.
named=$(helm show chart "$package" | sed -n "s/^  org\\.opencontainers\\.image\\.revision: [\"']\\{0,1\\}\\([a-f0-9]*\\)[\"']\\{0,1\\}\$/\\1/p")
[ "$named" = "$commit" ] || fail "the package's Chart.yaml names the commit '$named', not '$commit'"
printf '%s runs %s, built from %s\n' "$package" "$rendered" "$commit"
