#!/bin/sh
# The devbox CLI that the workflows' own jobs install is named twice in each use of
# devbox-install-action: `devbox-version`, and `sha256-checksum`, the SHA-256 of the binary
# `devbox` in that version's devbox_<version>_linux_amd64.tar.gz. A job that installs it fails
# when the two do not belong together, and those jobs run only on main and on a schedule: no
# check of a pull request installs it. This script is that check, and what writes the checksum.
#
#   sh scripts/devbox-cli.sh check   fails unless the checksum in the workflows is that version's
#   sh scripts/devbox-cli.sh write   writes that version's checksum beside every devbox-version
#
# `check` is a line of scripts/ci.sh. `write` is what Renovate runs on its branch after it has
# raised devbox-version (renovate.json, postUpgradeTasks), so the pull request has both; run by
# hand after a version was changed by hand, it does the same. Both are idempotent.
#
# The archive comes from the release on GitHub, and is first held against the release's own
# checksums.txt. What was computed is kept in build/devbox-cli/<version>.sha256, so a second
# run on the same machine downloads nothing.
#
# sh, curl, tar, sha256sum, sed, awk: it runs in Renovate's image, which has no more, and
# Renovate runs one command with no shell around it.
set -eu
cd "$(dirname "$0")/.."

mode=${1:-}
case "$mode" in check|write) ;; *) echo "usage: sh scripts/devbox-cli.sh check|write" >&2; exit 2 ;; esac

files=$(grep -l '^ *devbox-version:' .github/workflows/*.yml) || { echo "devbox-cli: no workflow names a devbox-version" >&2; exit 1; }
# shellcheck disable=SC2086 # a list of files
versions=$(sed -n 's/^ *devbox-version: *\([^ ]*\) *$/\1/p' $files | sort -u)
[ "$(printf '%s\n' "$versions" | wc -l)" = 1 ] || { echo "devbox-cli: the workflows name more than one devbox-version: $(printf '%s' "$versions" | tr '\n' ' ')" >&2; exit 1; }
version=$versions
printf '%s\n' "$version" | grep -qx '[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*' || { echo "devbox-cli: '$version' is not a version x.y.z" >&2; exit 1; }

is_sha() { printf '%s\n' "$1" | grep -qx '[a-f0-9]\{64\}'; }

mkdir -p build/devbox-cli
kept=build/devbox-cli/$version.sha256
sum=""
if [ -f "$kept" ]; then sum=$(cat "$kept"); fi
if ! is_sha "$sum"; then
    archive=devbox_${version}_linux_amd64.tar.gz
    url=https://github.com/jetify-com/devbox/releases/download/$version
    work=$(mktemp -d "${TMPDIR:-/tmp}/devbox-cli.XXXXXX")
    trap 'rm -rf "$work"' EXIT INT TERM
    curl -fsSL --retry 3 -o "$work/checksums.txt" "$url/checksums.txt" || { echo "devbox-cli: no checksums.txt in the release $version of jetify-com/devbox" >&2; exit 1; }
    curl -fsSL --retry 3 -o "$work/$archive" "$url/$archive" || { echo "devbox-cli: $archive could not be downloaded" >&2; exit 1; }
    listed=$(awk -v f="$archive" '$2 == f { print $1 }' "$work/checksums.txt")
    got=$(sha256sum "$work/$archive" | cut -d' ' -f1)
    if ! is_sha "$listed" || [ "$listed" != "$got" ]; then
        echo "devbox-cli: $archive is not the file the release's checksums.txt lists (listed '${listed:-nothing}', downloaded $got)" >&2; exit 1
    fi
    tar -xzf "$work/$archive" -C "$work" devbox || { echo "devbox-cli: $archive holds no file devbox" >&2; exit 1; }
    sum=$(sha256sum "$work/devbox" | cut -d' ' -f1)
    is_sha "$sum" || { echo "devbox-cli: no SHA-256 of the binary" >&2; exit 1; }
    printf '%s\n' "$sum" > "$kept"
fi

if [ "$mode" = write ]; then
    for f in $files; do
        sed -i "s|^\( *sha256-checksum:\) .*|\1 $sum # the devbox binary in devbox_${version}_linux_amd64.tar.gz|" "$f"
    done
    echo "devbox-cli: devbox $version, checksum $sum written to: $(printf '%s' "$files" | tr '\n' ' ')"
    exit 0
fi

bad=0
for f in $files; do
    sed -n 's/^ *sha256-checksum: *\([a-f0-9]*\).*/\1/p' "$f" > build/devbox-cli/have
    while read -r have; do
        if [ "$have" != "$sum" ]; then
            bad=1
            echo "devbox-cli: $f has the checksum $have beside devbox-version $version, and the binary of $version has $sum. sh scripts/devbox-cli.sh write" >&2
        fi
    done < build/devbox-cli/have
done
[ "$bad" = 0 ] || exit 1
echo "devbox-cli: devbox $version, and the checksum in the workflows is its binary's"
