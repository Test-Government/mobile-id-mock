#!/bin/sh
# Tests of what can be tested of publishing without a registry, part of `devbox run ci`: the
# versions (scripts/version.sh), the switch (scripts/ok-flow.sh) as the repository has it and
# both ways in a made-up repository, and the choice of the version, the order and the refusals
# of scripts/publish.sh itself, there, with stand-ins for docker, crane, helm, gh and the
# scripts it calls. Last, looks at text: what starts publish.yml and its publishing job, what
# that job's token may do, no test input for the DEMO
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
expect 0 '^1\.2\.3$' "version: nothing taken in a made-up repository: the file's x.y.z" next_of
expect 0 '^1\.2\.3$' "version: tags of other minors and majors take nothing, however high" next_of v1.1.3 v1.1.900 v1.3.3 v2.2.3 1.20.7 latest
expect 0 '^1\.2\.3$' "version: the file's z is the floor: numbers below it do not lower the release" next_of v1.2.0 v1.2.1 1.2.2
expect 0 '^1\.2\.4$' "version: the file's z is taken: the next" next_of v1.2.3
expect 0 '^1\.2\.9$' "version: one more than the highest, as a git tag or as a chart version names it: the holes 1.2.6 and 1.2.7 are not filled" next_of v1.2.5 1.2.4 v1.2.3 v1.2.8
expect 0 '^1\.2\.31$' "version: far above the file's z as well" next_of v1.2.30
expect 0 '^1\.2\.11$' "version: the numbers are compared as numbers: 10 is above 9" next_of v1.2.9 1.2.10
expect 0 '^1\.2\.101$' "version: and 100 above 99" next_of 1.2.100 v1.2.99 v1.2.9
expect 0 '^1\.2\.3$' "version: a pre-release, a build named by its commit and anything that only looks like the file's x.y take nothing" \
    next_of v1.2.9-rc1 1.2.9-dev.20261203 1.2.9+build v11.2.9 x1.2.9 vv1.2.9 1.2.9.1 v1.2.09 1.2. 1.2 sha-0123abc '' ' v1.2.9' 'v1.2.9 '
expect 1 "the taken version 'v1\.2\.1234567890' has a patch number of more than 9 digits" "version: a patch number too long to count with is refused, not guessed at" next_of v1.2.4 v1.2.1234567890
printf 'version = "1.3.0-SNAPSHOT"\n' > "$versions/build.gradle.kts"
expect 0 '^1\.3\.0$' "version: the file raised to the next minor: its first release is x.y.0, whatever the minor before had" next_of v1.2.3 v1.2.4 1.2.57
expect 0 '^1\.3\.1$' "version: and the next one follows it" next_of v1.2.3 v1.2.4 1.2.57 v1.3.0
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
# says so in $STATE/token, writes its arguments as they are to $STATE/args, and a login writes
# what it was given on its standard input to $STATE/stdin. `sleep` is a stand-in too and does
# not wait. Nothing here reaches a registry, a cluster or GitHub.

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
echo "drift-gate $*" >> "$STATE/args"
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
echo "image-scan $*" >> "$STATE/args"
[ -z "${GH_TOKEN:-}" ] || echo "image-scan" >> "$STATE/token"
[ ! -f "$STATE/scan-fails" ]
STAND_IN
cat > "$sandbox/scripts/chart-package.sh" << 'STAND_IN'
#!/bin/sh
# VERSION DIGEST OUT_DIR: the "package" is a text file that says which image it runs.
echo "chart-package $1 $2" >> "$STATE/calls"
echo "chart-package $*" >> "$STATE/args"
[ -z "${GH_TOKEN:-}" ] || echo "chart-package" >> "$STATE/token"
mkdir -p "$3"
echo "ghcr.io/test-government/mobile-id-mock:v$1@$2" > "$3/mobile-id-mock-$1.tgz"
STAND_IN
cat > "$sandbox/scripts/e2e.sh" << 'STAND_IN'
#!/bin/sh
login=$(jq --raw-output '.auths["ghcr.io"].auth | @base64d' "$E2E_PULL_SECRET_FILE")
echo "e2e chart=$(basename "$E2E_CHART") runs=$(cat "$E2E_CHART") login=$login" >> "$STATE/calls"
echo "e2e $*" >> "$STATE/args"
[ -z "${GH_TOKEN:-}" ] || echo "e2e" >> "$STATE/token"
[ ! -f "$STATE/e2e-fails" ]
STAND_IN

cat > "$work/bin/stand-in" << 'STAND_IN'
#!/bin/sh
# docker, crane, helm, gh and sleep. A reference is a file under $STATE/refs that holds its digest.
tool=$(basename "$0")
# "Without a login" is a call whose Docker configuration is a directory with nothing in it,
# and for helm, whose registry configuration is a file in that directory that is not there. A
# call that names a configuration of any other kind is neither that nor the job's login.
who=
if [ -n "${DOCKER_CONFIG+set}" ] || [ -n "${HELM_REGISTRY_CONFIG+set}" ]; then
    who="anonymous "
    if [ ! -d "${DOCKER_CONFIG:-}" ] || [ -n "$(ls -A "$DOCKER_CONFIG")" ]; then
        who="half-anonymous "
    elif [ "$tool" = helm ]; then
        registry_config=${HELM_REGISTRY_CONFIG:-}
        if [ "$(dirname "$registry_config")" != "$DOCKER_CONFIG" ] || [ -e "$registry_config" ]; then
            who="half-anonymous "
        fi
    fi
fi
echo "$who$tool $*" >> "$STATE/calls"
echo "$tool $*" >> "$STATE/args"
[ -z "${GH_TOKEN:-}" ] || echo "$tool $1" >> "$STATE/token"
key() {
    printf '%s' "$1" | tr '/:@' '___'
}
built=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
case "$tool $1" in
    "docker login" | "helm registry") printf '%s %s: %s\n' "$tool" "$1" "$(cat)" >> "$STATE/stdin" ;;
    "sleep "*) ;;
    "docker buildx")
        [ "$2" = build ] || exit 0
        while [ $# -gt 0 ]; do
            [ "$1" != --metadata-file ] || metadata=$2
            shift
        done
        printf '{"containerimage.digest":"%s"}\n' "$built" > "$metadata"
        echo "$built" > "$STATE/refs/$(key "ghcr.io/test-government/mobile-id-mock@$built")"
        ;;
    "crane ls")
        # The tags of a repository: what stands under its name and is no digest. A repository
        # nothing was pushed to does not exist.
        if [ -f "$STATE/ls-answers" ]; then
            echo "GET https://ghcr.io/v2/: $(cat "$STATE/ls-answers")" >&2
            exit 1
        fi
        [ ! -f "$STATE/ls-is-empty" ] || exit 0
        prefix=$(key "$2")_
        found=
        for file in "$STATE/refs/$prefix"*; do
            [ -f "$file" ] || continue
            found=1
            name=${file#"$STATE/refs/$prefix"}
            case $name in
                sha256_*) ;;
                *) echo "$name" ;;
            esac
        done
        if [ -z "$found" ]; then
            echo "GET https://ghcr.io/v2/: NAME_UNKNOWN: repository name not known to registry" >&2
            exit 1
        fi
        ;;
    "crane digest")
        if [ "$who" != "" ] && [ -f "$STATE/image-private" ]; then
            echo "GET https://ghcr.io/v2/: UNAUTHORIZED: authentication required" >&2
            exit 1
        fi
        if [ -f "$STATE/digest-answers" ]; then
            echo "GET https://ghcr.io/v2/: $(cat "$STATE/digest-answers")" >&2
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
        # $STATE/push-fails: how many pushes the registry still fails.
        fails=0
        [ ! -f "$STATE/push-fails" ] || fails=$(cat "$STATE/push-fails")
        if [ "$fails" -gt 0 ]; then
            echo $((fails - 1)) > "$STATE/push-fails"
            echo 'Error: failed to perform "Tag" on destination: not found' >&2
            exit 1
        fi
        version=$(basename "$2" .tgz)
        version=${version#mobile-id-mock-}
        cp "$2" "$STATE/refs/$(key "ghcr.io/test-government/charts/mobile-id-mock:$version")"
        ;;
    "helm show")
        [ ! -f "$STATE/chart-private" ] || { echo "Error: unauthorized" >&2; exit 1; }
        [ -f "$STATE/refs/$(key "ghcr.io/test-government/charts/mobile-id-mock:$5")" ]
        ;;
    "gh api")
        # --method POST repos/<repository>/git/refs --raw-field ref=refs/tags/<tag> --raw-field sha=<commit>:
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
        # $STATE/api-lies: an answer that all went well, and no reference.
        [ -f "$STATE/api-lies" ] || git --git-dir "$ORIGIN" update-ref "$ref" "$sha"
        ;;
    "gh release")
        # create <tag> … --verify-tag: no release without the git tag.
        git --git-dir "$ORIGIN" rev-parse --quiet --verify "refs/tags/$3" > /dev/null \
            || { echo "gh: tag $3 doesn't exist in the repo" >&2; exit 1; }
        [ ! -f "$STATE/release-fails" ] || { echo "gh: HTTP 502: Server Error" >&2; exit 1; }
        ;;
    *) echo "stand-in: unexpected: $tool $*" >&2; exit 64 ;;
esac
STAND_IN
chmod +x "$work/bin/stand-in"
for tool in docker crane helm gh sleep; do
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
    : > "$STATE/args"
    : > "$STATE/stdin"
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
    env -u GITHUB_STEP_SUMMARY -u DOCKER_CONFIG -u HELM_REGISTRY_CONFIG PATH="$work/bin:$PATH" GITHUB_ACTIONS=true GITHUB_EVENT_NAME=push \
        GITHUB_RUN_ATTEMPT=1 GITHUB_REPOSITORY=Test-Government/mobile-id-mock GITHUB_REF=refs/heads/main GITHUB_ACTOR=somebody \
        GH_TOKEN=made-up-token "$@" sh "$sandbox/scripts/publish.sh" release
}

# The calls that matter, one per line, in the order they were made.
calls() {
    sed -n -e 's/^\(drift-gate\)$/\1/p' -e 's/^docker \(login\) .*/\1/p' -e 's/^docker buildx \(build\) .*/\1/p' \
        -e 's/^image-scan .* \(linux\/[a-z0-9]*\)$/scan \1/p' -e 's/^\(chart-package\) .*/\1/p' -e 's/^\(e2e\) .*/\1/p' \
        -e 's/^helm \(push\) .*/\1/p' -e 's/^\(sleep [0-9]*\)$/\1/p' -e 's/^anonymous crane digest .*/anonymous image/p' -e 's/^anonymous helm show .*/anonymous chart/p' \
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

before_push="drift-gate,login,build,anonymous image,scan linux/amd64,scan linux/arm64,chart-package,e2e"
before_tag="$before_push,push,anonymous chart"

registry
expect 0 "Released \`v1.2.3\` of \`$commit\`" "release: released" publish
cp "$work/out" "$work/release.out"
then_calls "$before_tag,tag v1.2.3,git tag v1.2.3,release v1.2.3" \
    "release: gate, build by digest, ask for the image without a login, scan both platforms, package, install, push the chart, ask for it without a login, then the image tag, then the git tag, then the GitHub release"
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
expect 0 "^anonymous crane digest $made_up@$digest\$" \
    "release: the image is asked for by its digest, before it has a tag, with an empty directory as the Docker configuration" cat "$STATE/calls"
expect 0 "^anonymous helm show chart oci://$made_up_chart --version 1\\.2\\.3\$" \
    "release: the chart is asked for with that directory as the Docker configuration and a file that is not there as helm's" cat "$STATE/calls"
with_a_login() {
    if grep -E -- '^(half-)?anonymous ' "$STATE/calls" | grep -v -E -- '^anonymous (crane digest|helm show) '; then
        return 1
    fi
    echo "two calls without a login"
}
expect 0 'two calls without a login' "release: and every other call has the configuration the job logged in to" with_a_login
logins() {
    tr '\n' ',' < "$STATE/stdin" | sed 's/,$//'
}
expect 0 '^docker login: made-up-token,helm registry: made-up-token$' "release: the two logins get the token on their standard input" logins
expect 0 '^docker login ghcr\.io --username somebody --password-stdin$' "release: and their arguments are known to this test" cat "$STATE/args"
# The token, and the form it has in the kind node's pull secret: in nothing the script wrote
# to the log and in no argument of anything it called.
token_unseen() {
    encoded=$(jq --raw-output --null-input '"somebody:made-up-token" | @base64')
    if grep -n -F -e made-up-token -e "$encoded" "$@"; then
        return 1
    fi
    echo "the token is in neither"
}
expect 0 'the token is in neither' "release: the token is not in the script's output and not in an argument of anything it called" \
    token_unseen "$work/release.out" "$STATE/args"
expect 1 '^[0-9]+:e2e .*login=somebody:made-up-token' "release: and the check fails for a file that has it" token_unseen "$STATE/calls"
then_token "drift-gate,gh api,gh release" \
    "release: the token is in the environment of the DEMO gate and of gh, for the git tag and the release, and of nothing else: not the build, the scan, the install, helm or crane"
then_is "$made_up:v1.2.3" "$digest" "release: the image tag is on the digest that was built"
then_is "$made_up_chart:1.2.3" "$made_up:v1.2.3@$digest" "release: the chart runs that tag at that digest"
then_git_tags "v1.2.3" "release: the git tag is on the commit that was built"
expect 0 "^gh api --method POST repos/Test-Government/mobile-id-mock/git/refs --raw-field ref=refs/tags/v1.2.3 --raw-field sha=$commit --silent\$" \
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

# The version: one more than the highest number that a git tag, an image tag or a chart has.
registry
has "$made_up:v1.2.3" "$another"
expect 0 "Released \`v1.2.4\`" "version: a failed run left the image tag v1.2.3 and nothing else: the release is 1.2.4" publish
then_calls "$before_tag,tag v1.2.4,git tag v1.2.4,release v1.2.4" "version: and writes under that number only"
then_is "$made_up:v1.2.3" "$another" "version: the image tag that existed is as it was"
then_git_tags "v1.2.4" "version: and its number gets no git tag"

registry
has "$made_up_chart:1.2.3" x
expect 0 "Released \`v1.2.4\`" "version: a failed run left the chart 1.2.3 and nothing else: the release is 1.2.4" publish
then_is "$made_up_chart:1.2.3" x "version: the chart that existed is as it was"
then_is "$made_up:v1.2.3" nothing "version: and its number gets no image tag"

registry
git_tag v1.2.3
git_tag v1.2.4
has "$made_up:v1.2.5" "$another"
has "$made_up_chart:1.2.6" x
git_tag v1.2.8
expect 0 "Released \`v1.2.9\`" "version: git tags, an image tag and a chart, each on a number of its own: one more than the highest, and the hole 1.2.7 stays" publish
then_git_tags "v1.2.3,v1.2.4,v1.2.8,v1.2.9" "version: the git tags that existed are as they were"
then_is "$made_up:v1.2.7" nothing "version: nothing is written into the hole"

# 1.2.3 and 1.2.4 were released; then the chart and the image tag of 1.2.3 were deleted.
registry
git_tag v1.2.4
has "$made_up:v1.2.4" "$another"
has "$made_up_chart:1.2.4" x
expect 0 "Released \`v1.2.5\`" "version: a number below the highest that became free is not used again" publish
then_is "$made_up_chart:1.2.3" nothing "version: so no release comes out below one that exists"

registry
has "$made_up:v1.2.9" "$another"
has "$made_up_chart:1.2.10" x
expect 0 "Released \`v1.2.11\`" "version: numbers that only the registry has count, and as numbers: 1.2.10 is above 1.2.9" publish
then_git_tags "v1.2.11" "version: the git tag is that one"

registry
git_tag v1.2.0
git_tag v1.2.1
has "$made_up:v1.2.2" "$another"
expect 0 "Released \`v1.2.3\`" "version: everything taken is below the file's z: the release is the file's" publish

registry
git_tag v1.1.9
git_tag v1.3.0
git_tag 1.2.7
git_tag release-1.2.8
has "$made_up:v2.2.9" "$another"
has "$made_up:sha-0123abc" "$another"
has "$made_up:latest" "$another"
has "$made_up_chart:1.2.9-dev.20261203" x
has "$made_up_chart:1.1.50" x
expect 0 "Released \`v1.2.3\`" "version: another minor, a pre-release, a build named by its commit and a git tag of another form take nothing" publish

registry
git_tag v1.2.3
git_tag v1.2.9
has "$made_up:v1.2.9" "$another"
has "$made_up_chart:1.2.9" x
printf 'version = "1.3.0-SNAPSHOT"\n' > "$sandbox/build.gradle.kts"
git -C "$sandbox" -c user.name=test -c user.email=test@example.invalid commit --quiet --all --message 'the next minor'
git -C "$sandbox" push --quiet origin main
expect 0 "Released \`v1.3.0\`" "version: the file raised to the next minor: the release is its x.y.0" publish
then_git_tags "v1.2.3,v1.2.9,v1.3.0@other" "version: on the commit that raised it"
: > "$STATE/calls"
expect 0 "Released \`v1.3.1\`" "version: and the push after it is x.y.1" publish
git -C "$sandbox" reset --quiet --hard "$commit"
git -C "$sandbox" push --quiet --force origin main

# A list that leaves out what exists: the name is asked for by itself before anything is built.
registry
has "$made_up:v1.2.3" "$another"
: > "$STATE/ls-is-empty"
expect 1 "the image tag v1\\.2\\.3 exists \\($another\\), and the list of the image's tags did not lead past it" \
    "version: the registry lists no tag and has the image tag of the number chosen: refused" publish
then_calls "drift-gate,login" "version: and nothing is built"
then_is "$made_up:v1.2.3" "$another" "version: the image tag is as it was"

registry
has "$made_up_chart:1.2.3" x
: > "$STATE/ls-is-empty"
expect 1 "the chart 1\\.2\\.3 exists, and the list of the chart's versions did not lead past it" \
    "version: the registry lists no version and has the chart of the number chosen: refused" publish
then_calls "drift-gate,login" "version: and nothing is built"
then_is "$made_up_chart:1.2.3" x "version: the chart is as it was"

for answer in 'unexpected status code 503 Service Unavailable' 'DENIED: denied' 'UNAUTHORIZED: authentication required' 'TOOMANYREQUESTS: rate limited' 'MANIFEST_UNKNOWN: manifest unknown'; do
    registry
    printf '%s\n' "$answer" > "$STATE/ls-answers"
    expect 1 "could not be listed, and a list that could not be had is not an empty one.*$answer" \
        "version: the registry answers '$answer' when asked for the tags: that is not 'none'" publish
    then_calls "drift-gate,login" "version: then nothing is built"
done

for answer in 'unexpected status code 503 Service Unavailable' 'DENIED: denied' 'UNAUTHORIZED: authentication required' 'TOOMANYREQUESTS: rate limited'; do
    registry
    printf '%s\n' "$answer" > "$STATE/digest-answers"
    expect 1 "could not be found out, and what cannot be found out is not absent.*$answer" \
        "version: the registry answers '$answer' when asked for the number chosen: that is not 'free'" publish
    then_calls "drift-gate,login" "version: then nothing is built"
done

for answer in 'NAME_UNKNOWN: repository name not known to registry' 'unexpected status code 404 Not Found (HEAD responses have no body, use GET for details)'; do
    registry
    printf '%s\n' "$answer" > "$STATE/ls-answers"
    printf '%s\n' "$answer" > "$STATE/digest-answers"
    expect 1 "the registry does not have the digest" "version: the registry answers '$answer': no package yet, no tags, and the build goes on" publish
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
then_calls "drift-gate,login,build,anonymous image,scan linux/amd64" "release: then nothing is installed, pushed or tagged"
then_git_tags "" "release: and there is no git tag"

registry
: > "$STATE/e2e-fails"
expect 1 '.' "release: the install on kind fails" publish
then_calls "$before_push" "release: then no chart is pushed and no tag is written"
then_git_tags "" "release: and there is no git tag"

# A private image package ends the run before a chart exists that would run it.
registry
: > "$STATE/image-private"
: > "$STATE/chart-private"
expect 1 "the image \\($made_up\\) cannot be pulled without a login.*No chart was pushed" \
    "release: the image private: the run fails" publish
then_calls "drift-gate,login,build,anonymous image" "release: before the scan, the install and any push of a chart"
then_is "$made_up_chart:1.2.3" nothing "release: the registry has no chart"
then_git_tags "" "release: and there is no git tag"
# The image made public, the next push: the number was not used.
rm "$STATE/image-private"
: > "$STATE/calls"
expect 1 "the chart \\($made_up_chart\\) cannot be pulled without a login.*The chart 1\\.2\\.3 stays" \
    "release: the next push takes the same number, and fails at the chart, which is private too" publish
then_calls "$before_tag" "release: the chart was pushed and asked for, and no tag is written"

registry
: > "$STATE/chart-private"
expect 1 "the chart \\($made_up_chart\\) cannot be pulled without a login" "release: only the chart private" publish
then_calls "$before_tag" "release: no tag is written"
# What that run left is a chart 1.2.3 without an image tag and without a git tag. The packages
# made public, the next push:
rm "$STATE/chart-private"
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: after a run that failed behind its chart's push, the next push takes the next number" publish
then_is "$made_up:v1.2.3" nothing "release: and the number that run left is never tagged"
then_git_tags "v1.2.4" "release: in the registry or in the repository"

# The registry fails the chart's push, once and for good.
registry
echo 1 > "$STATE/push-fails"
expect 0 "Released \`v1.2.3\`" "release: the registry fails the chart's push once: it is asked again, and the release is made" publish
then_calls "$before_push,push,sleep 15,push,anonymous chart,tag v1.2.3,git tag v1.2.3,release v1.2.3" "release: after a wait, with the same file"
then_is "$made_up_chart:1.2.3" "$made_up:v1.2.3@$digest" "release: the chart is the one that was installed"

registry
echo 2 > "$STATE/push-fails"
expect 0 "Released \`v1.2.3\`" "release: the registry fails the push twice: the third is the last, and it is enough" publish
then_calls "$before_push,push,sleep 15,push,sleep 30,push,anonymous chart,tag v1.2.3,git tag v1.2.3,release v1.2.3" "release: after two waits"

registry
echo 3 > "$STATE/push-fails"
expect 1 "the registry did not take the chart build/publish/mobile-id-mock-1\\.2\\.3\\.tgz" "release: the registry fails the push three times: the job fails" publish
then_calls "$before_push,push,sleep 15,push,sleep 30,push" "release: after three pushes and no fourth, and nothing is asked for or tagged"
then_is "$made_up_chart:1.2.3" nothing "release: the registry has no chart"
then_is "$made_up:v1.2.3" nothing "release: and no image tag"
then_git_tags "" "release: and there is no git tag"

registry
: > "$STATE/api-fails"
expect 1 'Resource not accessible' "release: GitHub refuses the git tag: the job fails" publish
then_calls "$before_tag,tag v1.2.3,git tag v1.2.3" "release: after the image tag, and no GitHub release is made"
then_git_tags "" "release: there is no git tag, so none without an image"
rm "$STATE/api-fails"
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: the next push takes the next number" publish
then_git_tags "v1.2.4" "release: and 1.2.3 stays an image and a chart without a git tag"

# GitHub answers that the tag was made, and the repository has none.
registry
: > "$STATE/api-lies"
expect 1 "the repository's tag v1\\.2\\.3 is '', not $commit" "release: the git tag is not there after GitHub said it was made: the job fails" publish
then_calls "$before_tag,tag v1.2.3,git tag v1.2.3" "release: and no GitHub release is made"

# The last step fails: everything of 1.2.3 but the GitHub release (docs/releasing.md, "When a
# release fails", has what an owner does then).
registry
: > "$STATE/release-fails"
expect 1 "FAILED: the GitHub release v1\\.2\\.3 was not made\\. Image, chart and git tag of 1\\.2\\.3 exist: an owner makes the release by hand" \
    "release: GitHub fails the release: the job fails and says what an owner does" publish
then_calls "$before_tag,tag v1.2.3,git tag v1.2.3,release v1.2.3" "release: as the last step"
then_is "$made_up:v1.2.3" "$digest" "release: the image tag exists"
then_is "$made_up_chart:1.2.3" "$made_up:v1.2.3@$digest" "release: the chart exists"
then_git_tags "v1.2.3" "release: the git tag exists, on the commit"
unreleased() {
    if grep -- 'Released' "$work/out"; then
        return 1
    fi
    echo "not called released"
}
expect 0 'not called released' "release: and the summary does not call it released" unreleased
rm "$STATE/release-fails"
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: the next push is the next version" publish
then_calls "$before_tag,tag v1.2.4,git tag v1.2.4,release v1.2.4" "release: and writes nothing of 1.2.3 again"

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

# The job that publishes, from the same text: what it waits for, when it runs and what its token
# may do. release_job FILE WHAT prints one of the three in one line.
release_job() {
    awk -v what="$2" '
        /^ *#/ || /^ *$/ { next }
        /^jobs: *$/ { jobs = 1; next }
        jobs && /^  [A-Za-z0-9_-]+: *$/ { job = $1; key = ""; next }
        job != "release:" { next }
        /^    [a-z-]+:/ { key = $1; line = $0; sub(/^    [a-z-]+: */, "", line); if (key == what ":") text = line; next }
        /^      / && key == what ":" { sub(/^ +/, ""); sub(/ +#.*$/, ""); text = text (text == "" ? "" : "\n") $0 }
        END { print text }
    ' "$1"
}

# release_job_holds FILE: fails, naming each, when one of the three is not what it has to be.
release_job_holds() {
    wrong=0
    needs=$(release_job "$1" needs)
    [ "$needs" = '[ci, e2e]' ] || { echo "release needs '$needs', not [ci, e2e]"; wrong=1; }
    condition=$(release_job "$1" if | tr '\n' ' ' | sed -e 's/^>- *//' -e 's/  */ /g' -e 's/ $//')
    [ "$condition" = "github.repository == 'Test-Government/mobile-id-mock' && github.event_name == 'push' && github.run_attempt == 1 && github.ref == 'refs/heads/main'" ] \
        || { echo "release runs if '$condition': not this repository, a push, the first attempt and main, each and nothing else"; wrong=1; }
    permissions=$(release_job "$1" permissions | sort | tr '\n' ',' | sed 's/,$//')
    [ "$permissions" = "actions: read,contents: write,issues: read,packages: write" ] \
        || { echo "release has the permissions '$permissions', not the four of publishing"; wrong=1; }
    [ "$wrong" = 0 ] || return 1
    echo "release waits for ci and e2e, runs for the first attempt of a push to main here, and has four permissions"
}
expect 0 '^release waits for ci and e2e' \
    "workflow: release needs ci and e2e, runs only here, for a push, on the first attempt, on main, and its token has contents and packages to write, actions and issues to read" \
    release_job_holds .github/workflows/publish.yml
sed 's/^    needs: \[ci, e2e\]$/    needs: [ci]/' .github/workflows/publish.yml > "$work/publish-needs.yml"
expect 1 "release needs '\\[ci\\]'" "workflow: and the check fails for a release that does not wait for e2e" release_job_holds "$work/publish-needs.yml"
sed 's/ && github.run_attempt == 1//' .github/workflows/publish.yml > "$work/publish-rerun.yml"
expect 1 "release runs if .*not this repository, a push, the first attempt and main" "workflow: for one that runs on a re-run" release_job_holds "$work/publish-rerun.yml"
sed "s/github.event_name == 'push'/github.event_name != 'pull_request'/" .github/workflows/publish.yml > "$work/publish-event.yml"
expect 1 "release runs if .*not this repository, a push, the first attempt and main" "workflow: for one that runs for another event" release_job_holds "$work/publish-event.yml"
sed "s/ && github.ref == 'refs\/heads\/main'\$//" .github/workflows/publish.yml > "$work/publish-ref.yml"
expect 1 "release runs if .*not this repository, a push, the first attempt and main" "workflow: for one that runs on any ref" release_job_holds "$work/publish-ref.yml"
awk '{ print } /^ *issues: read / { sub(/issues: read.*$/, "id-token: write"); print }' .github/workflows/publish.yml > "$work/publish-more.yml"
expect 1 "release has the permissions 'actions: read,contents: write,id-token: write,issues: read,packages: write'" \
    "workflow: for one whose token may do more" release_job_holds "$work/publish-more.yml"
sed '/^ *actions: read /d' .github/workflows/publish.yml > "$work/publish-less.yml"
expect 1 "release has the permissions 'contents: write,issues: read,packages: write'" "workflow: and for one whose token may do less" release_job_holds "$work/publish-less.yml"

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
    "workflows: the job that publishes and the two of the DEMO check restore no cache" \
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
