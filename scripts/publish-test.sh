#!/bin/sh
# Tests of what can be tested of publishing without a registry, part of `devbox run ci`: the
# versions (scripts/version.sh), the switch (scripts/ok-flow.sh) as the repository has it and
# both ways in a made-up repository, and the choice of the version, the order and the refusals
# of scripts/publish.sh itself, there, with stand-ins for docker, crane, helm, gh and the
# scripts it calls. Last, looks at text: what starts publish.yml, no test input for the DEMO
# gate in publish.sh or a workflow, no cache in the workflows' own jobs, and in scripts/e2e.sh
# no Gradle call where E2E_CHART is set.
set -eu
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# expect CODE PATTERN NAME COMMAND...: the command ends with CODE and its output matches PATTERN.
expect() {
    want=$1
    pattern=$2
    name=$3
    shift 3
    code=0
    "$@" > "$work/out" 2>&1 || code=$?
    if [ "$code" != "$want" ] || ! grep -Eq -- "$pattern" "$work/out"; then
        printf 'FAILED: %s: exit code %s (expected %s), output expected to match "%s":\n' "$name" "$code" "$want" "$pattern"
        sed 's/^/    /' "$work/out"
        failures=$((failures + 1))
    else
        printf 'passed: %s\n' "$name"
    fi
}

project=$(sh scripts/version.sh project)
base=${project%-SNAPSHOT}

expect 0 '^[0-9]+\.[0-9]+\.[0-9]+-SNAPSHOT$' "version: the project's version is x.y.z-SNAPSHOT" sh scripts/version.sh project
expect 0 "^$base\$" "version: nothing taken: the next release is the file's x.y.z" sh scripts/version.sh next < /dev/null
expect 1 'usage' "version: there is no other question" sh scripts/version.sh dev

# next_of TAKEN...: the next version in a made-up repository whose file says 1.2.3-SNAPSHOT.
versions=$work/versions
mkdir -p "$versions/scripts"
cp scripts/version.sh "$versions/scripts/"
printf 'version = "1.2.3-SNAPSHOT"\n' > "$versions/build.gradle.kts"
next_of() {
    printf '%s\n' "$@" | sh "$versions/scripts/version.sh" next
}
expect 0 '^1\.2\.3$' "version: tags of other minors and below the file's z take nothing" next_of v1.1.3 v1.3.3 v2.2.3 v1.2.2 v1.2.30 latest
expect 0 '^1\.2\.4$' "version: the file's z is taken: the next" next_of v1.2.3
expect 0 '^1\.2\.6$' "version: the lowest free number, as a git tag or as a chart version names it" next_of v1.2.5 1.2.4 v1.2.3 v1.2.8
expect 0 '^1\.2\.3$' "version: a number that only begins or ends like the file's takes nothing" next_of v1.2.3-rc1 v11.2.3 1.2.34 x1.2.3
all_taken() {
    awk 'BEGIN { for (n = 3; n < 1003; n++) print "v1.2." n }' | sh "$versions/scripts/version.sh" next
}
expect 1 'every version from 1\.2\.3 to 1\.2\.1002 is taken: raise the version' "version: the search ends: a thousand taken numbers fail" all_taken
printf 'version = "1.2.3"\n' > "$versions/build.gradle.kts"
expect 1 'is not x\.y\.z-SNAPSHOT' "version: a file with a release's version is refused" next_of
printf 'version = "1.2-SNAPSHOT"\n' > "$versions/build.gradle.kts"
expect 1 'is not x\.y\.z-SNAPSHOT' "version: so is any other form" sh "$versions/scripts/version.sh" project

. scripts/ok-flow.sh
case $OK_FLOW in
    0)
        expect 0 'Nothing was published: publishing is CLOSED' "publish: closed, a push publishes nothing and ends well" \
            env -u GITHUB_STEP_SUMMARY sh scripts/publish.sh release
        ;;
    1)
        expect 1 'this runs in the publishing workflow only' "publish: open, and refused outside the workflow" \
            env -u GITHUB_ACTIONS -u GITHUB_STEP_SUMMARY sh scripts/publish.sh release
        ;;
    *)
        printf 'FAILED: OK_FLOW in scripts/ok-flow.sh is "%s", neither 0 nor 1\n' "$OK_FLOW"
        failures=$((failures + 1))
        ;;
esac
expect 1 'usage' "publish: the word release is required" sh scripts/publish.sh
expect 1 'usage' "publish: and there is no other mode" sh scripts/publish.sh candidate

# --- scripts/publish.sh with the switch open ------------------------------------------------
#
# A made-up repository: this publish.sh and version.sh, the switch set to 1, the version
# 1.2.3-SNAPSHOT, and stand-ins for everything publish.sh calls. The stand-ins keep a registry
# as files under $STATE/refs and write every call to $STATE/calls, so that a test can say what
# was done and in which order. The git tags are real ones, in the made-up repository's origin,
# a directory: `gh api` makes them there. Each stand-in that finds GH_TOKEN in its environment
# says so in $STATE/token. Nothing here reaches a registry, a cluster or GitHub.

sandbox=$work/repo
STATE=$work/state
ORIGIN=$work/origin.git
export STATE ORIGIN
mkdir -p "$sandbox/scripts" "$sandbox/src/main/resources" "$work/bin"
cp scripts/publish.sh scripts/version.sh "$sandbox/scripts/"
printf 'OK_FLOW=1\n' > "$sandbox/scripts/ok-flow.sh"
printf 'version = "1.2.3-SNAPSHOT"\n' > "$sandbox/build.gradle.kts"
printf 'Version: made up\n' > "$sandbox/src/main/resources/demo-version.txt"
printf 'build/\n' > "$sandbox/.gitignore"

cat > "$sandbox/scripts/drift-gate.sh" << 'STAND_IN'
#!/bin/sh
echo "drift-gate${*:+ $*}" >> "$STATE/calls"
[ -z "${GH_TOKEN:-}" ] || echo "drift-gate" >> "$STATE/token"
case ${STUB_GATE:-0} in
    0) echo "drift-gate: PASSED" ;;
    refused) echo "drift-gate: REFUSED: the newest verdict is 'drift'." >&2; exit 10 ;;
    ten) exit 10 ;;
    *) echo "drift-gate: FAILED: the runs could not be listed" >&2; exit 1 ;;
esac
STAND_IN
cat > "$sandbox/scripts/image-scan.sh" << 'STAND_IN'
#!/bin/sh
echo "image-scan $*" >> "$STATE/calls"
[ -z "${GH_TOKEN:-}" ] || echo "image-scan" >> "$STATE/token"
[ ! -f "$STATE/scan-fails" ]
STAND_IN
cat > "$sandbox/scripts/chart-package.sh" << 'STAND_IN'
#!/bin/sh
# VERSION DIGEST OUT_DIR: the "package" is a text file that says which image it runs.
echo "chart-package $1 $2" >> "$STATE/calls"
[ -z "${GH_TOKEN:-}" ] || echo "chart-package" >> "$STATE/token"
mkdir -p "$3"
echo "ghcr.io/test-government/mobile-id-mock:v$1@$2" > "$3/mobile-id-mock-$1.tgz"
STAND_IN
cat > "$sandbox/scripts/e2e.sh" << 'STAND_IN'
#!/bin/sh
login=$(jq --raw-output '.auths["ghcr.io"].auth | @base64d' "$E2E_PULL_SECRET_FILE")
echo "e2e chart=$(basename "$E2E_CHART") runs=$(cat "$E2E_CHART") login=$login" >> "$STATE/calls"
[ -z "${GH_TOKEN:-}" ] || echo "e2e" >> "$STATE/token"
[ ! -f "$STATE/e2e-fails" ]
STAND_IN

cat > "$work/bin/stand-in" << 'STAND_IN'
#!/bin/sh
# docker, crane, helm and gh. A reference is a file under $STATE/refs that holds its digest.
tool=$(basename "$0")
who=
[ -z "${DOCKER_CONFIG:-}" ] || who="anonymous "
echo "$who$tool $*" >> "$STATE/calls"
[ -z "${GH_TOKEN:-}" ] || echo "$tool $1" >> "$STATE/token"
key() {
    printf '%s' "$1" | tr '/:@' '___'
}
built=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
case "$tool $1" in
    "docker login" | "helm registry") cat > /dev/null ;;
    "docker buildx")
        [ "$2" = build ] || exit 0
        while [ $# -gt 0 ]; do
            [ "$1" != --metadata-file ] || metadata=$2
            shift
        done
        printf '{"containerimage.digest":"%s"}\n' "$built" > "$metadata"
        echo "$built" > "$STATE/refs/$(key "ghcr.io/test-government/mobile-id-mock@$built")"
        ;;
    "crane digest")
        if [ -n "$who" ] && [ -f "$STATE/image-private" ]; then
            echo "GET https://ghcr.io/v2/: UNAUTHORIZED: authentication required" >&2
            exit 1
        fi
        if [ -f "$STATE/registry-answers" ]; then
            echo "GET https://ghcr.io/v2/: $(cat "$STATE/registry-answers")" >&2
            exit 1
        fi
        if [ -f "$STATE/refs/$(key "$2")" ]; then
            # An image's file holds its digest; a chart's holds what it runs, and has some digest.
            case $(cat "$STATE/refs/$(key "$2")") in
                sha256:*) cat "$STATE/refs/$(key "$2")" ;;
                *) echo sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc ;;
            esac
        else
            echo "GET https://ghcr.io/v2/: MANIFEST_UNKNOWN: manifest unknown" >&2
            exit 1
        fi
        ;;
    "crane tag")
        # A registry moves a tag when asked. That publish.sh never asks is what the tests hold.
        echo "${2##*@}" > "$STATE/refs/$(key "${2%%@*}:$3")"
        ;;
    "helm push")
        version=$(basename "$2" .tgz)
        version=${version#mobile-id-mock-}
        cp "$2" "$STATE/refs/$(key "ghcr.io/test-government/charts/mobile-id-mock:$version")"
        ;;
    "helm show")
        [ ! -f "$STATE/chart-private" ] || { echo "Error: unauthorized" >&2; exit 1; }
        [ -f "$STATE/refs/$(key "ghcr.io/test-government/charts/mobile-id-mock:$5")" ]
        ;;
    "gh api")
        # --method POST repos/<repository>/git/refs --field ref=refs/tags/<tag> --field sha=<commit>:
        # GitHub makes the reference, and refuses one that exists.
        [ "$2 $3 $4" = "--method POST repos/Test-Government/mobile-id-mock/git/refs" ] \
            || { echo "stand-in: unexpected: $tool $*" >&2; exit 64; }
        while [ $# -gt 0 ]; do
            case $1 in
                ref=*) ref=${1#ref=} ;;
                sha=*) sha=${1#sha=} ;;
            esac
            shift
        done
        [ ! -f "$STATE/api-fails" ] || { echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1; }
        if git --git-dir "$ORIGIN" rev-parse --quiet --verify "$ref" > /dev/null; then
            echo "gh: Reference already exists (HTTP 422)" >&2
            exit 1
        fi
        git --git-dir "$ORIGIN" update-ref "$ref" "$sha"
        ;;
    "gh release")
        # create <tag> … --verify-tag: no release without the git tag.
        git --git-dir "$ORIGIN" rev-parse --quiet --verify "refs/tags/$3" > /dev/null \
            || { echo "gh: tag $3 doesn't exist in the repo" >&2; exit 1; }
        ;;
    *) echo "stand-in: unexpected: $tool $*" >&2; exit 64 ;;
esac
STAND_IN
chmod +x "$work/bin/stand-in"
for tool in docker crane helm gh; do
    ln -s stand-in "$work/bin/$tool"
done

git init --quiet --bare --initial-branch main "$ORIGIN"
git -C "$sandbox" init --quiet --initial-branch main
git -C "$sandbox" add .
git -C "$sandbox" -c user.name=test -c user.email=test@example.invalid commit --quiet --message 'a made-up commit'
git -C "$sandbox" remote add origin "$ORIGIN"
git -C "$sandbox" push --quiet origin main

made_up=ghcr.io/test-government/mobile-id-mock
made_up_chart=ghcr.io/test-government/charts/mobile-id-mock
digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
another=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
commit=$(git -C "$sandbox" rev-parse HEAD)

# registry: an empty one, and a repository without a tag. has REFERENCE CONTENT: something in
# the registry. git_tag TAG: a tag in the repository, on the made-up commit.
registry() {
    rm -rf "$STATE"
    mkdir -p "$STATE/refs"
    : > "$STATE/calls"
    : > "$STATE/token"
    git --git-dir "$ORIGIN" for-each-ref --format='delete %(refname)' refs/tags | git --git-dir "$ORIGIN" update-ref --stdin
}

has() {
    printf '%s\n' "$2" > "$STATE/refs/$(printf '%s' "$1" | tr '/:@' '___')"
}

git_tag() {
    git --git-dir "$ORIGIN" update-ref "refs/tags/$1" "$commit"
}

# publish NAME=VALUE...: the made-up publish.sh in the workflow's environment, changed as given.
publish() {
    env -u GITHUB_STEP_SUMMARY -u DOCKER_CONFIG PATH="$work/bin:$PATH" GITHUB_ACTIONS=true GITHUB_EVENT_NAME=push \
        GITHUB_RUN_ATTEMPT=1 GITHUB_REPOSITORY=Test-Government/mobile-id-mock GITHUB_REF=refs/heads/main GITHUB_ACTOR=somebody \
        GH_TOKEN=made-up-token "$@" sh "$sandbox/scripts/publish.sh" release
}

# The calls that matter, one per line, in the order they were made.
calls() {
    sed -n -e 's/^\(drift-gate\)$/\1/p' -e 's/^docker \(login\) .*/\1/p' -e 's/^docker buildx \(build\) .*/\1/p' \
        -e 's/^image-scan .* \(linux\/[a-z0-9]*\)$/scan \1/p' -e 's/^\(chart-package\) .*/\1/p' -e 's/^\(e2e\) .*/\1/p' \
        -e 's/^helm \(push\) .*/\1/p' -e 's/^anonymous crane digest .*/anonymous image/p' -e 's/^anonymous helm show .*/anonymous chart/p' \
        -e 's/^crane \(tag\) .* \(.*\)$/\1 \2/p' -e 's/^gh api .* ref=refs\/tags\/\([^ ]*\) .*/git tag \1/p' \
        -e 's/^gh \(release\) create \([^ ]*\) .*/\1 \2/p' "$STATE/calls" | tr '\n' ',' | sed 's/,$//'
}

# then_calls EXPECTED NAME: what the last run of publish.sh did, as a test case.
then_calls() {
    done_calls=$(calls)
    if [ "$done_calls" = "$1" ]; then
        printf 'passed: %s\n' "$2"
    else
        printf 'FAILED: %s:\n    expected %s\n    was      %s\n' "$2" "$1" "$done_calls"
        failures=$((failures + 1))
    fi
}

# then_token EXPECTED NAME: which of the stand-ins had GH_TOKEN in their environment in the last run.
then_token() {
    had_token=$(tr '\n' ',' < "$STATE/token" | sed 's/,$//')
    if [ "$had_token" = "$1" ]; then
        printf 'passed: %s\n' "$2"
    else
        printf 'FAILED: %s:\n    expected %s\n    was      %s\n' "$2" "$1" "$had_token"
        failures=$((failures + 1))
    fi
}

# then_is REFERENCE CONTENT NAME: what the registry has under REFERENCE; "nothing" when it has nothing.
then_is() {
    file=$STATE/refs/$(printf '%s' "$1" | tr '/:@' '___')
    content=nothing
    [ ! -f "$file" ] || content=$(cat "$file")
    if [ "$content" = "$2" ]; then
        printf 'passed: %s\n' "$3"
    else
        printf 'FAILED: %s:\n    expected %s\n    was      %s\n' "$3" "$2" "$content"
        failures=$((failures + 1))
    fi
}

# then_git_tags EXPECTED NAME: the tags of the repository, in one line, each with "@other" when
# it is not on the made-up commit.
then_git_tags() {
    tags=$(git --git-dir "$ORIGIN" for-each-ref --format='%(refname:short) %(objectname)' refs/tags \
        | sed -e "s/ $commit\$//" -e 's/ .*$/@other/' | tr '\n' ',' | sed 's/,$//')
    if [ "$tags" = "$1" ]; then
        printf 'passed: %s\n' "$2"
    else
        printf 'FAILED: %s:\n    expected %s\n    was      %s\n' "$2" "$1" "$tags"
        failures=$((failures + 1))
    fi
}

before_tag="drift-gate,login,build,scan linux/amd64,scan linux/arm64,chart-package,e2e,push,anonymous image,anonymous chart"

registry
expect 0 "Released \`v1.2.3\` of \`$commit\`" "release: released" publish
then_calls "$before_tag,tag v1.2.3,git tag v1.2.3,release v1.2.3" \
    "release: gate, build by digest, scan both platforms, package, install, push the chart, ask without a login, then the image tag, then the git tag, then the GitHub release"
expect 0 "^e2e chart=mobile-id-mock-1.2.3.tgz runs=$made_up:v1.2.3@$digest login=somebody:made-up-token\$" \
    "release: what is installed is the package that is pushed, it runs the pushed digest, and the node gets the job's login" \
    cat "$STATE/calls"
expect 0 ' --driver-opt image=moby/buildkit:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[a-f0-9]{64}( |$)' \
    "release: the builder is a BuildKit named by version and digest" grep -- '^docker buildx create' "$STATE/calls"
expect 0 'push-by-digest=true' "release: the build pushes by digest and names no tag" grep -- '^docker buildx build' "$STATE/calls"
untagged() {
    if grep -E -- '^docker buildx build.* (--tag|-t) ' "$STATE/calls"; then
        return 1
    fi
    echo "no tag"
}
expect 0 'no tag' "release: the build is given no tag" untagged
expect 0 ' --label org\.opencontainers\.image\.version=1\.2\.3 ' "release: the image's version label is the release's" grep -- '^docker buildx build' "$STATE/calls"
expect 0 "^anonymous crane digest $made_up@$digest\$" "release: the image is asked for without a login by its digest, before it has a tag" cat "$STATE/calls"
then_token "drift-gate,gh api,gh release" \
    "release: the token is in the environment of the DEMO gate and of gh, for the git tag and the release, and of nothing else: not the build, the scan, the install, helm or crane"
then_is "$made_up:v1.2.3" "$digest" "release: the image tag is on the digest that was built"
then_is "$made_up_chart:1.2.3" "$made_up:v1.2.3@$digest" "release: the chart runs that tag at that digest"
then_git_tags "v1.2.3" "release: the git tag is on the commit that was built"
expect 0 "^gh api --method POST repos/Test-Government/mobile-id-mock/git/refs --field ref=refs/tags/v1.2.3 --field sha=$commit --silent\$" \
    "release: the git tag is made through the API, on that commit" cat "$STATE/calls"
expect 0 '^gh release create v1\.2\.3 .*--verify-tag --generate-notes .*--notes-file ' \
    "release: the GitHub release takes the tag that exists, the facts and GitHub's generated notes" cat "$STATE/calls"
unfloating() {
    if grep -E -- '^gh release create.* --draft|^crane tag .* (latest|sha-[0-9a-f]+|v?[0-9]+(\.[0-9]+)?)$' "$STATE/calls"; then
        return 1
    fi
    echo "published, and no other tag"
}
expect 0 'published, and no other tag' "release: it is no draft, and there is no latest, no sha-<commit> and no vx or vx.y" unfloating

# The same registry and repository, the next push: nothing of 1.2.3 is written again.
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: the next push is the next version" publish
then_calls "$before_tag,tag v1.2.4,git tag v1.2.4,release v1.2.4" "release: and it writes under that version only"
then_git_tags "v1.2.3,v1.2.4" "release: both git tags exist"

# The version: the lowest number that is free in all three places.
registry
has "$made_up:v1.2.3" "$another"
expect 0 "1\\.2\\.3 is not free: the registry has the image tag v1\\.2\\.3" "version: a failed run left the image tag v1.2.3: that number is passed over" publish
then_calls "$before_tag,tag v1.2.4,git tag v1.2.4,release v1.2.4" "version: and the release is 1.2.4"
then_is "$made_up:v1.2.3" "$another" "version: the image tag that existed is as it was"
then_git_tags "v1.2.4" "version: and the number passed over gets no git tag"

registry
has "$made_up_chart:1.2.3" x
expect 0 "1\\.2\\.3 is not free: the registry has the chart 1\\.2\\.3" "version: a failed run left the chart 1.2.3: that number is passed over" publish
then_calls "$before_tag,tag v1.2.4,git tag v1.2.4,release v1.2.4" "version: and the release is 1.2.4"
then_is "$made_up_chart:1.2.3" x "version: the chart that existed is as it was"
then_is "$made_up:v1.2.3" nothing "version: and its number gets no image tag"

registry
git_tag v1.2.3
git_tag v1.2.4
has "$made_up:v1.2.5" "$another"
has "$made_up_chart:1.2.6" x
git_tag v1.2.8
expect 0 "Released \`v1.2.7\`" "version: git tags, an image tag and a chart, each on a number of its own: the lowest that none has" publish
then_git_tags "v1.2.3,v1.2.4,v1.2.7,v1.2.8" "version: the git tags that existed are as they were"

registry
n=3
while [ "$n" -lt 23 ]; do
    has "$made_up:v1.2.$n" "$another"
    n=$((n + 1))
done
expect 1 "20 versions in a row have an image tag or a chart in the registry and no git tag" "version: the search in the registry ends" publish
then_calls "drift-gate,login" "version: and nothing is built"

for answer in 'unexpected status code 503 Service Unavailable' 'DENIED: denied' 'UNAUTHORIZED: authentication required' 'TOOMANYREQUESTS: rate limited'; do
    registry
    printf '%s\n' "$answer" > "$STATE/registry-answers"
    expect 1 "could not be found out, and what cannot be found out is not absent.*$answer" \
        "version: the registry answers '$answer': that is not 'free'" publish
    then_calls "drift-gate,login" "version: then nothing is built"
done

for answer in 'NAME_UNKNOWN: repository name not known to registry' 'unexpected status code 404 Not Found (HEAD responses have no body, use GET for details)'; do
    registry
    printf '%s\n' "$answer" > "$STATE/registry-answers"
    expect 1 "the registry does not have the digest" "version: the registry answers '$answer': free, and the build goes on" publish
    then_calls "drift-gate,login,build" "version: as far as the registry lets it"
done

registry
printf 'version = "1.2.3"\n' > "$sandbox/build.gradle.kts"
git -C "$sandbox" -c user.name=test -c user.email=test@example.invalid commit --quiet --all --message 'a version without -SNAPSHOT'
expect 1 'is not x\.y\.z-SNAPSHOT' "version: a file with a release's version releases nothing" publish
then_calls "drift-gate,login" "version: and nothing is built"
git -C "$sandbox" reset --quiet --hard "$commit"

# A step that fails ends the run, and nothing that stands behind it has happened.
registry
: > "$STATE/scan-fails"
expect 1 '.' "release: the scan fails" publish
then_calls "drift-gate,login,build,scan linux/amd64" "release: then nothing is installed, pushed or tagged"
then_git_tags "" "release: and there is no git tag"

registry
: > "$STATE/e2e-fails"
expect 1 '.' "release: the install on kind fails" publish
then_calls "drift-gate,login,build,scan linux/amd64,scan linux/arm64,chart-package,e2e" "release: then no chart is pushed and no tag is written"
then_git_tags "" "release: and there is no git tag"

registry
: > "$STATE/image-private"
: > "$STATE/chart-private"
expect 1 "cannot be pulled without a login: the image \\($made_up\\); the chart \\($made_up_chart\\);" \
    "release: both packages private: one failure names both" publish
then_calls "$before_tag" "release: both packages were pushed and asked for, and no tag is written"
then_git_tags "" "release: and there is no git tag"

registry
: > "$STATE/chart-private"
expect 1 "cannot be pulled without a login: the chart \\($made_up_chart\\);" "release: only the chart private" publish
then_calls "$before_tag" "release: no tag is written"
# What that run left is a chart 1.2.3 without an image tag and without a git tag. The packages
# made public, the next push:
rm "$STATE/chart-private"
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: after a run that failed behind its chart's push, the next push takes the next number" publish
then_is "$made_up:v1.2.3" nothing "release: and the number that run left is never tagged"
then_git_tags "v1.2.4" "release: in the registry or in the repository"

registry
: > "$STATE/api-fails"
expect 1 'Resource not accessible' "release: GitHub refuses the git tag: the job fails" publish
then_calls "$before_tag,tag v1.2.3,git tag v1.2.3" "release: after the image tag, and no GitHub release is made"
then_git_tags "" "release: there is no git tag, so none without an image"
rm "$STATE/api-fails"
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: the next push takes the next number" publish
then_git_tags "v1.2.4" "release: and 1.2.3 stays an image and a chart without a git tag"

registry
expect 0 "Nothing was published: the DEMO gate refused. the newest verdict is 'drift'." \
    "release: the gate refuses: the job ends well and says that nothing was published" publish STUB_GATE=refused
then_calls "drift-gate" "release: and it did not log in"

registry
expect 1 "the DEMO gate did not work \\(exit code 1\\)" "release: the gate fails: the job fails" publish STUB_GATE=failed
then_calls "drift-gate" "release: and it did not log in"

registry
expect 1 "gave no reason: it did not work" "release: a refusal's exit code without a refusal is a gate that failed" publish STUB_GATE=ten
then_calls "drift-gate" "release: and it did not log in"

registry
expect 1 "only Test-Government/mobile-id-mock publishes" "release: refused in a fork" publish GITHUB_REPOSITORY=somebody/mobile-id-mock
expect 1 "only a push publishes" "release: refused for an event that is no push" publish GITHUB_EVENT_NAME=workflow_dispatch
expect 1 "a re-run publishes nothing" "release: refused on a second attempt" publish GITHUB_RUN_ATTEMPT=2
expect 1 "a release is a commit of main" "release: refused on a branch" publish GITHUB_REF=refs/heads/feature
expect 1 "a release is a commit of main" "release: refused on a tag: no tag starts a release" publish GITHUB_REF=refs/tags/v1.2.3
expect 1 "this runs in the publishing workflow only" "release: refused outside a workflow" publish GITHUB_ACTIONS=
then_calls "" "release: and none of these got as far as the gate"
then_git_tags "" "release: or made a git tag"

# A re-run of a run that released: nothing more.
registry
expect 0 "Released \`v1.2.3\`" "release: a first attempt releases" publish
: > "$STATE/calls"
expect 1 "a re-run publishes nothing" "release: and its re-run is refused" publish GITHUB_RUN_ATTEMPT=2
then_calls "" "release: having called nothing"
then_git_tags "v1.2.3" "release: so one push is one version"

# The switch closed, whatever scripts/ok-flow.sh of this repository says today: the made-up
# repository's file says 0 for these cases, and 1 again after them.
printf 'OK_FLOW=0\n' > "$sandbox/scripts/ok-flow.sh"
registry
expect 0 'Nothing was published: publishing is CLOSED \(OK_FLOW=0' "switch: closed, a push publishes nothing and ends well" publish
then_calls "" "switch: closed, it does not get as far as the gate or the registry"
printf 'OK_FLOW=2\n' > "$sandbox/scripts/ok-flow.sh"
registry
expect 0 'Nothing was published: publishing is CLOSED' "switch: any value but 1 is closed" publish
then_calls "" "switch: and nothing is called"
then_git_tags "" "switch: and no git tag is made"
printf 'OK_FLOW=1\n' > "$sandbox/scripts/ok-flow.sh"
registry
expect 0 "Released \`v1.2.3\`" "switch: open again, the same push releases" publish

# --- the workflow has one way in --------------------------------------------------------------
#
# From the text of publish.yml: it starts on a push to main and on nothing else (no tag, no
# workflow_dispatch), and one run at a time without cancelling the one in progress, which is
# what keeps two runs from choosing the same version.

# triggers FILE: what stands under `on:`, in one line.
triggers() {
    awk '
        /^ *#/ || /^ *$/ { next }
        /^on:/ { on = 1; next }
        on && /^[^ ]/ { on = 0 }
        on { gsub(/^ +| +$/, ""); printf "%s ", $0 }
        END { print "" }
    ' "$1"
}
expect 0 '^push: branches: \[main\] $' "workflow: publish.yml starts on a push to main and on nothing else" triggers .github/workflows/publish.yml
one_at_a_time() {
    awk '
        /^concurrency:/ { c = 1; next }
        c && /^[^ #]/ { c = 0 }
        c && /^  group: publish *$/ { group = 1 }
        c && /^  cancel-in-progress: false *$/ { keep = 1 }
        END { if (group && keep) print "one run at a time, none cancelled in progress"; else { print "publish.yml lacks concurrency: group: publish, cancel-in-progress: false"; exit 1 } }
    ' "$1"
}
expect 0 'one run at a time' "workflow: its runs are one at a time, and none is cancelled in progress" one_at_a_time .github/workflows/publish.yml
sed 's/^  cancel-in-progress: false$/  cancel-in-progress: true/' .github/workflows/publish.yml > "$work/publish-cancels.yml"
expect 1 'lacks concurrency' "workflow: and the check fails for a workflow that cancels a run in progress" one_at_a_time "$work/publish-cancels.yml"

# --- the DEMO gate is asked, not told --------------------------------------------------------
#
# scripts/drift-gate.sh takes made-up inputs (DRIFT_*) only when called with --test, and fails
# when it finds one without it (scripts/drift-test.sh). What is held here: publish.sh calls the
# gate without an argument (the cases above count a call with one as no call of the gate), and
# neither it nor a workflow names such an input.

no_test_inputs() {
    if grep -n -e 'DRIFT_' -e 'drift-gate\.sh.*--test' scripts/publish.sh .github/workflows/*.yml; then
        return 1
    fi
    echo "no test input"
}
expect 0 'no test input' "gate: neither scripts/publish.sh nor a workflow gives the DEMO gate a test input" no_test_inputs

# --- no cache, and a named devbox, where something is published, DEMO is asked or an issue written
#
# From the text of the two workflows that install devbox themselves (the gate's jobs are the
# organisation's shared job, whose token only reads). devbox-install-action restores two
# caches unless told otherwise: the Nix store (enable-cache) and the devbox CLI (refresh-cli).
# A cache of the repository is written by other jobs, so each use of the action here has to
# say `enable-cache: false` and `refresh-cli: true`, and no step may call actions/cache.
# The same uses name the devbox they install: a version and the checksum of its binary, which
# the action compares only when it installs and not when it restores the CLI from a cache.

# no_cache FILE...: fails, naming the use, when a use of the action in FILE lacks either line.
no_cache() {
    awk '
        function close_use() {
            if (!use) return
            uses++
            if (!(off && fresh)) { bad = 1; print file ": the use of devbox-install-action at line " use " may restore a cache" }
            use = 0
        }
        FNR == 1 { close_use(); file = FILENAME }
        /^ *#/ { next }
        /actions\/cache/ { bad = 1; print FILENAME ":" FNR ": " $0 }
        /^ *- / { close_use() }
        /uses: *jetify-com\/devbox-install-action@/ { use = FNR; off = 0; fresh = 0; next }
        use && /^ *enable-cache: *false *$/ { off = 1 }
        use && /^ *refresh-cli: *true *$/ { fresh = 1 }
        END { close_use(); if (!bad) print uses + 0 " use(s) of devbox-install-action, none with a cache"; exit bad }
    ' "$@"
}

# pinned FILE...: fails unless every use of the action names a devbox version and the checksum
# of its binary, and all of them the same two.
pinned() {
    awk '
        function close_use() {
            if (!use) return
            uses++
            if (version == "" || sum == "") { bad = 1; print file ": the use of devbox-install-action at line " use " lacks devbox-version x.y.z or sha256-checksum" }
            pins[version " " sum] = 1
            use = 0
        }
        FNR == 1 { close_use(); file = FILENAME }
        /^ *#/ { next }
        /^ *- / { close_use() }
        /uses: *jetify-com\/devbox-install-action@/ { use = FNR; version = ""; sum = ""; next }
        use && /^ *devbox-version: *[0-9]+\.[0-9]+\.[0-9]+ *$/ { version = $2 }
        use && /^ *sha256-checksum: *[a-f0-9]+ *(#.*)?$/ && length($2) == 64 { sum = $2 }
        END {
            close_use()
            for (pin in pins) { n++; last = pin }
            if (n > 1) { bad = 1; print "the uses of devbox-install-action name " n " different pairs of version and checksum" }
            if (!bad) { split(last, pair, " "); print uses + 0 " use(s) of devbox-install-action, all with devbox " pair[1] " and one checksum" }
            exit bad
        }
    ' "$@"
}

expect 0 '^3 use\(s\) of devbox-install-action, all with devbox [0-9.]+ and one checksum$' \
    "workflows: the same jobs install devbox by one version and the checksum of its binary" \
    pinned .github/workflows/publish.yml .github/workflows/demo-drift.yml
sed '/^ *sha256-checksum:/d' .github/workflows/publish.yml > "$work/publish-no-checksum.yml"
expect 1 'publish-no-checksum.yml: the use of devbox-install-action at line [0-9]+ lacks' \
    "workflows: and the check fails for a use without the checksum" pinned "$work/publish-no-checksum.yml"
sed 's/^\( *devbox-version:\) .*/\1 0.0.1/' .github/workflows/demo-drift.yml > "$work/demo-drift-other.yml"
expect 1 'name 2 different pairs of version and checksum' \
    "workflows: or when one workflow is raised and the other is not" pinned .github/workflows/publish.yml "$work/demo-drift-other.yml"

expect 0 '^3 use\(s\) of devbox-install-action, none with a cache$' \
    "workflows: the jobs that publish, ask DEMO or write the issue restore no cache" \
    no_cache .github/workflows/publish.yml .github/workflows/demo-drift.yml
sed 's/^\( *\)refresh-cli: true$/\1refresh-cli: false/' .github/workflows/publish.yml > "$work/publish-cli-cache.yml"
expect 1 'publish-cli-cache.yml: the use of devbox-install-action at line [0-9]+ may restore a cache' \
    "workflows: and the check fails for a job that takes the devbox CLI from a cache" no_cache "$work/publish-cli-cache.yml"
sed 's/^\( *\)enable-cache: false$/\1enable-cache: true/' .github/workflows/demo-drift.yml > "$work/demo-drift-cache.yml"
expect 1 'demo-drift-cache.yml: the use of devbox-install-action at line [0-9]+ may restore a cache' \
    "workflows: or the Nix store" no_cache "$work/demo-drift-cache.yml"

# --- no Gradle beside the publishing token ---------------------------------------------------
#
# scripts/publish.sh calls scripts/e2e.sh with E2E_CHART while it holds the token that writes
# the packages. Gradle runs the wrapper's jar, plugins and test dependencies as programs, so
# e2e.sh may call it only where E2E_CHART is empty. This reads the text of the script and does
# not run it: a line that names gradle has to stand in the `then` part of an
# `if [ -z "$E2E_CHART" ]; then`, written exactly so, on a line of its own. Anything else that
# names gradle fails, a guard written another way included.

# gradle_without_chart FILE: fails, naming the lines, when FILE calls Gradle outside that guard.
gradle_without_chart() {
    # shellcheck disable=SC2016 # $0 is awk's, and $E2E_CHART is the text looked for
    awk '
        /^ *#/ { next }
        /^ *(elif|else)( |$)/ { guard[depth] = 0 }
        /^ *fi( |;|$)/ { depth-- }
        /gradle/ {
            calls++
            guarded = 0
            for (i = 1; i <= depth; i++) if (guard[i]) guarded = 1
            if (!guarded) { bad = 1; print "Gradle outside the guard, line " FNR ": " $0 }
        }
        /^ *if / && !/; *fi *$/ { depth++; guard[depth] = ($0 ~ /^ *if \[ -z "\$E2E_CHART" \]; then *$/) }
        END { if (!bad) print calls + 0 " Gradle call(s), none with E2E_CHART"; exit bad }
    ' "$1"
}

expect 0 'Gradle call\(s\), none with E2E_CHART' "e2e: Gradle runs only where E2E_CHART is empty" gradle_without_chart scripts/e2e.sh
# The same script with its guards taken out, to see that the check above can fail.
# shellcheck disable=SC2016 # $E2E_CHART is the text looked for
sed 's/^\( *\)if \[ -z "\$E2E_CHART" \]; then$/\1if true; then/' scripts/e2e.sh > "$work/e2e-unguarded.sh"
expect 1 'Gradle outside the guard, line [0-9]+: .*gradlew' "e2e: and the check fails for the script without its guards" gradle_without_chart "$work/e2e-unguarded.sh"

if [ "$failures" -ne 0 ]; then
    printf '\npublish-test: %s case(s) failed\n' "$failures" >&2
    exit 1
fi
printf '\npublish-test: all cases passed\n'
