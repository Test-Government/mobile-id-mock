#!/bin/sh
# Packages helm/mobile-id-mock for publishing: under the version of the release and with the
# image it was built with as the default, by digest. The chart in the repository is not touched.
#
#   sh scripts/chart-package.sh VERSION DIGEST OUT_DIR
#
#   VERSION   the chart's version and appVersion: x.y.z, the release's. The default image tag
#             is v + appVersion, as the chart has it: chart x.y.z runs image vx.y.z
#   DIGEST    sha256:… of the image: the default of image.digest, so that the chart runs these
#             bytes whatever the tag points to, and before the tag exists
#
# Writes OUT_DIR/mobile-id-mock-VERSION.tgz and checks that its defaults render that image.
# scripts/chart.sh runs it with a made-up release; scripts/publish.sh with a real one.
set -eu
cd "$(dirname "$0")/.."

chart=helm/mobile-id-mock

fail() {
    printf 'chart-package: %s\n' "$*" >&2
    exit 1
}

[ $# -eq 3 ] || fail "usage: chart-package.sh VERSION DIGEST OUT_DIR"
version=$1
digest=$2
out=$3

printf '%s\n' "$digest" | grep -Eqx 'sha256:[a-f0-9]{64}' || fail "'$digest' is not a digest (sha256: and 64 hexadecimal digits)"
printf '%s\n' "$version" | grep -Eqx '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' \
    || fail "'$version' is not a release version x.y.z: nothing is published under another"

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

# Chart.yaml: the version of this release. The README's first line and values table follow it.
sed -e "s/^version: .*/version: $version/" -e "s/^appVersion: .*/appVersion: \"$version\"/" "$chart/Chart.yaml" > "$copy/Chart.yaml"
helm-docs --chart-search-root "$work/charts" --log-level warning

mkdir -p "$out"
helm package "$copy" --destination "$out" > /dev/null
package=$out/mobile-id-mock-$version.tgz
[ -f "$package" ] || fail "helm package did not write $package"

expected="ghcr.io/test-government/mobile-id-mock:v$version@$digest"
rendered=$(helm template check "$package" --set pki.baseUrl=http://pki.example.invalid:8082 --show-only templates/deployment.yaml \
    | sed -n 's/^ *image: //p')
[ "$rendered" = "$expected" ] || fail "the package's defaults run '$rendered', not '$expected'"
printf '%s runs %s\n' "$package" "$rendered"
