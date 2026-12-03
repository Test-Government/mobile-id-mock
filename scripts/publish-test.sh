#!/bin/sh
# Tests of what can be tested of publishing without a registry, part of `devbox run ci`: the
# versions (scripts/version.sh), the switch (scripts/ok-flow.sh) as the repository has it and
# both ways in a made-up repository, and the choice of the version, the order and the refusals
# of scripts/publish.sh itself, there, with stand-ins for docker, crane, helm, gh and the
# scripts it calls. Last, looks at text: what starts publish.yml and its publishing job, what
# that job's token may do, nothing in publish.sh that writes to the repository, no test input
# for the DEMO gate in publish.sh or a workflow, no cache in the workflows' own jobs, and in
# scripts/e2e.sh no Gradle call where E2E_CHART is set.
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
expect 0 '^1\.2\.9$' "version: one more than the highest, as an image tag or as a chart version names it: the holes 1.2.6 and 1.2.7 are not filled" next_of v1.2.5 1.2.4 v1.2.3 v1.2.8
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
# was done and in which order. The made-up repository's origin is a directory with real git
# tags, when a case puts one there: publish.sh is to make none and to read none. `gh` is a
# stand-in that knows no call: publish.sh is to make none, and one that is made is written
# down and fails. Each stand-in that finds GH_TOKEN in its environment says so in
# $STATE/token, writes its arguments as they are to $STATE/args, and a login writes what it
# was given on its standard input to $STATE/stdin. `sleep` is a stand-in too and does not
# wait. Nothing here reaches a registry, a cluster or GitHub.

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
# VERSION DIGEST COMMIT OUT_DIR: the "package" is a text file that says which image it runs.
echo "chart-package $1 $2 $3" >> "$STATE/calls"
echo "chart-package $*" >> "$STATE/args"
[ -z "${GH_TOKEN:-}" ] || echo "chart-package" >> "$STATE/token"
mkdir -p "$4"
echo "ghcr.io/test-government/mobile-id-mock:v$1@$2" > "$4/mobile-id-mock-$1.tgz"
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
# docker, crane, helm, gh and sleep. A reference is a file under $STATE/refs that holds its
# digest. No call of gh is known here: each ends in "unexpected", below.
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
        # $STATE/tag-fails: the registry refuses. $STATE/tag-lies: it says yes and has no tag.
        [ ! -f "$STATE/tag-fails" ] || { echo "PUT https://ghcr.io/v2/: DENIED: denied" >&2; exit 1; }
        [ -f "$STATE/tag-lies" ] || echo "${2##*@}" > "$STATE/refs/$(key "${2%%@*}:$3")"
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

# registry: an empty one. has REFERENCE CONTENT: something in the registry. git_tag TAG: a tag
# in the repository, on the made-up commit; no_git_tags takes them all away again.
registry() {
    rm -rf "$STATE"
    mkdir -p "$STATE/refs"
    : > "$STATE/calls"
    : > "$STATE/token"
    : > "$STATE/args"
    : > "$STATE/stdin"
}

has() {
    printf '%s\n' "$2" > "$STATE/refs/$(printf '%s' "$1" | tr '/:@' '___')"
}

git_tag() {
    git --git-dir "$ORIGIN" update-ref "refs/tags/$1" "$commit"
}

no_git_tags() {
    git --git-dir "$ORIGIN" for-each-ref --format='delete %(refname)' refs/tags | git --git-dir "$ORIGIN" update-ref --stdin
}

# publish NAME=VALUE...: the made-up publish.sh in the workflow's environment, changed as given.
publish() {
    env -u GITHUB_STEP_SUMMARY -u DOCKER_CONFIG -u HELM_REGISTRY_CONFIG PATH="$work/bin:$PATH" GITHUB_ACTIONS=true GITHUB_EVENT_NAME=push \
        GITHUB_RUN_ATTEMPT=1 GITHUB_REPOSITORY=Test-Government/mobile-id-mock GITHUB_REF=refs/heads/main GITHUB_ACTOR=somebody \
        GH_TOKEN=made-up-token "$@" sh "$sandbox/scripts/publish.sh" release
}

# The calls that matter, one per line, in the order they were made. A call of gh is one,
# whatever it asks.
calls() {
    sed -n -e 's/^\(drift-gate\)$/\1/p' -e 's/^docker \(login\) .*/\1/p' -e 's/^docker buildx \(build\) .*/\1/p' \
        -e 's/^image-scan .* \(linux\/[a-z0-9]*\)$/scan \1/p' -e 's/^\(chart-package\) .*/\1/p' -e 's/^\(e2e\) .*/\1/p' \
        -e 's/^helm \(push\) .*/\1/p' -e 's/^\(sleep [0-9]*\)$/\1/p' -e 's/^anonymous crane digest .*/anonymous image/p' -e 's/^anonymous helm show .*/anonymous chart/p' \
        -e 's/^crane \(tag\) .* \(.*\)$/\1 \2/p' -e 's/^\(gh .*\)$/\1/p' "$STATE/calls" | tr '\n' ',' | sed 's/,$//'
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
expect 0 "Released \`v1.2.3\` of \`$commit\`" "release: released" publish GITHUB_STEP_SUMMARY="$work/summary.md"
cp "$work/out" "$work/release.out"
then_calls "$before_tag,tag v1.2.3" \
    "release: gate, build by digest, ask for the image without a login, scan both platforms, package, install, push the chart, ask for it without a login, and the image tag last"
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
# No git tag names a release: the two artifacts name the commit themselves.
expect 0 " --label org\\.opencontainers\\.image\\.revision=$commit " "release: the image's revision label is the commit that was built" \
    grep -- '^docker buildx build' "$STATE/calls"
expect 0 "^chart-package 1\\.2\\.3 $digest $commit\$" "release: and the chart is packaged with that version, that digest and that commit" cat "$STATE/calls"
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
# to the log or to the summary and in no argument of anything it called.
token_unseen() {
    encoded=$(jq --raw-output --null-input '"somebody:made-up-token" | @base64')
    if grep -n -F -e made-up-token -e "$encoded" "$@"; then
        return 1
    fi
    echo "the token is in none of them"
}
expect 0 'the token is in none of them' "release: the token is not in the script's output, not in the summary and not in an argument of anything it called" \
    token_unseen "$work/release.out" "$work/summary.md" "$STATE/args"
expect 1 '^[0-9]+:e2e .*login=somebody:made-up-token' "release: and the check fails for a file that has it" token_unseen "$STATE/calls"
then_token "drift-gate" \
    "release: the token is in the environment of the DEMO gate and of nothing else: not the build, the scan, the install, helm or crane"
then_is "$made_up:v1.2.3" "$digest" "release: the image tag is on the digest that was built"
then_is "$made_up_chart:1.2.3" "$made_up:v1.2.3@$digest" "release: the chart runs that tag at that digest"
unfloating() {
    if grep -E -- '^crane tag .* (latest|sha-[0-9a-f]+|v?[0-9]+(\.[0-9]+)?)$' "$STATE/calls"; then
        return 1
    fi
    echo "no other tag"
}
expect 0 'no other tag' "release: there is no latest, no sha-<commit> and no vx or vx.y" unfloating

# Nothing in git: no call of gh, whatever it would ask, and no tag in the repository.
# no_gh FILE: fails, naming the calls, when FILE has a call of gh.
no_gh() {
    if grep -n -E -- '^((half-)?anonymous )?gh( |$)' "$1"; then
        return 1
    fi
    echo "gh was not called"
}
expect 0 'gh was not called' "release: gh is not called: no git tag is made and no GitHub release" no_gh "$STATE/calls"
printf 'crane tag %s@%s v1.2.3\ngh release create v1.2.3 --verify-tag\n' "$made_up" "$digest" > "$work/calls-with-gh"
expect 1 '^2:gh release create' "release: and the check fails for a run that called it" no_gh "$work/calls-with-gh"
then_git_tags "" "release: the repository has no tag"

# The record: the run's summary has the facts, as a table.
expect 0 "^Released \`v1\\.2\\.3\` of \`$commit\`:\$" "summary: says what was released, of which commit" cat "$work/summary.md"
expect 0 "^\\| Image \\| \`$made_up:v1\\.2\\.3@$digest\` \\(linux/amd64 linux/arm64\\)" "summary: the image with its tag, its digest and its platforms" cat "$work/summary.md"
expect 0 "^\\| Chart \\| \`oci://$made_up_chart\` version \`1\\.2\\.3\`" "summary: the chart and its version" cat "$work/summary.md"
expect 0 "^\\| Commit \\| \\[\`$commit\`\\]\\(https://github.com/Test-Government/mobile-id-mock/commit/$commit\\)" "summary: the commit, as a link" cat "$work/summary.md"
expect 0 '^\| DEMO \| compared with the fixtures of this commit: Version: made up \|$' "summary: DEMO's version line" cat "$work/summary.md"
expect 0 '^\| \| \|$' "summary: and the table has its head, so that it is one" cat "$work/summary.md"
expect 0 "^Released \`v1\\.2\\.3\` of \`$commit\`:\$" "summary: the log has the same" cat "$work/release.out"

# The same registry, the next push: nothing of 1.2.3 is written again.
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: the next push is the next version" publish
then_calls "$before_tag,tag v1.2.4" "release: and it writes under that version only"
then_is "$made_up:v1.2.3" "$digest" "release: the image tag of the release before is as it was"

# The version: one more than the highest number that an image tag or a chart has.
registry
has "$made_up:v1.2.3" "$another"
expect 0 "Released \`v1.2.4\`" "version: the image tag v1.2.3 exists and no chart of that number: the release is 1.2.4" publish
then_calls "$before_tag,tag v1.2.4" "version: and writes under that number only"
then_is "$made_up:v1.2.3" "$another" "version: the image tag that existed is as it was"
then_is "$made_up_chart:1.2.3" nothing "version: and its number gets no chart"

registry
has "$made_up_chart:1.2.3" x
expect 0 "Released \`v1.2.4\`" "version: a failed run left the chart 1.2.3 and nothing else: the release is 1.2.4" publish
then_is "$made_up_chart:1.2.3" x "version: the chart that existed is as it was"
then_is "$made_up:v1.2.3" nothing "version: and its number gets no image tag"

registry
has "$made_up:v1.2.3" "$another"
has "$made_up_chart:1.2.3" x
has "$made_up:v1.2.4" "$another"
has "$made_up_chart:1.2.4" x
has "$made_up:v1.2.5" "$another"
has "$made_up_chart:1.2.6" x
has "$made_up_chart:1.2.8" x
expect 0 "Released \`v1.2.9\`" "version: image tags and charts, some on a number of their own: one more than the highest, and the hole 1.2.7 stays" publish
then_is "$made_up:v1.2.7" nothing "version: nothing is written into the hole"
then_is "$made_up_chart:1.2.7" nothing "version: as an image tag or as a chart"
then_is "$made_up:v1.2.8" nothing "version: and a chart without an image tag does not get one"

# 1.2.3 and 1.2.4 were released; then the chart and the image tag of 1.2.3 were deleted.
registry
has "$made_up:v1.2.4" "$another"
has "$made_up_chart:1.2.4" x
expect 0 "Released \`v1.2.5\`" "version: a number below the highest that became free is not used again" publish
then_is "$made_up_chart:1.2.3" nothing "version: so no release comes out below one that exists"

registry
has "$made_up:v1.2.9" "$another"
has "$made_up_chart:1.2.10" x
expect 0 "Released \`v1.2.11\`" "version: the numbers are compared as numbers: 1.2.10 is above 1.2.9" publish

registry
has "$made_up:v1.2.0" "$another"
has "$made_up:v1.2.1" "$another"
has "$made_up_chart:1.2.2" x
expect 0 "Released \`v1.2.3\`" "version: everything taken is below the file's z: the release is the file's" publish

registry
has "$made_up:v1.1.9" "$another"
has "$made_up:v1.3.0" "$another"
has "$made_up:v2.2.9" "$another"
has "$made_up:sha-0123abc" "$another"
has "$made_up:latest" "$another"
has "$made_up_chart:1.2.9-dev.20261203" x
has "$made_up_chart:1.1.50" x
expect 0 "Released \`v1.2.3\`" "version: another minor, a pre-release and a build named by its commit take nothing" publish

# The repository's tags are no input: only the registry says what exists.
registry
git_tag v1.2.3
git_tag v1.2.9
expect 0 "Released \`v1.2.3\`" "version: a git tag takes no number: the release is what the registry leaves free" publish
then_git_tags "v1.2.3,v1.2.9" "version: and the repository's tags are as they were, with none more"
no_git_tags

registry
has "$made_up:v1.2.3" "$another"
has "$made_up:v1.2.9" "$another"
has "$made_up_chart:1.2.9" x
printf 'version = "1.3.0-SNAPSHOT"\n' > "$sandbox/build.gradle.kts"
git -C "$sandbox" -c user.name=test -c user.email=test@example.invalid commit --quiet --all --message 'the next minor'
git -C "$sandbox" push --quiet origin main
raised=$(git -C "$sandbox" rev-parse HEAD)
expect 0 "Released \`v1.3.0\` of \`$raised\`" "version: the file raised to the next minor: the release is its x.y.0, of the commit that raised it" publish
expect 0 "^chart-package 1\\.3\\.0 $digest $raised\$" "version: and its chart names that commit" cat "$STATE/calls"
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
then_is "$made_up:v1.2.3" nothing "release: and there is no image tag, so no release"

registry
: > "$STATE/e2e-fails"
expect 1 '.' "release: the install on kind fails" publish
then_calls "$before_push" "release: then no chart is pushed and no tag is written"
then_is "$made_up_chart:1.2.3" nothing "release: the registry has no chart"

# A private image package ends the run before a chart exists that would run it.
registry
: > "$STATE/image-private"
: > "$STATE/chart-private"
expect 1 "the image \\($made_up\\) cannot be pulled without a login.*No chart was pushed" \
    "release: the image private: the run fails" publish
then_calls "drift-gate,login,build,anonymous image" "release: before the scan, the install and any push of a chart"
then_is "$made_up_chart:1.2.3" nothing "release: the registry has no chart"
then_is "$made_up:v1.2.3" nothing "release: and no image tag"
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
# What that run left is a chart 1.2.3 without an image tag: a version that is no release. The
# packages made public, the next push:
rm "$STATE/chart-private"
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: after a run that failed behind its chart's push, the next push takes the next number" publish
then_is "$made_up:v1.2.3" nothing "release: and the number that run left is never tagged"
then_is "$made_up_chart:1.2.3" "$made_up:v1.2.3@$digest" "release: its chart stays as that run pushed it"

# The registry fails the chart's push, once and for good.
registry
echo 1 > "$STATE/push-fails"
expect 0 "Released \`v1.2.3\`" "release: the registry fails the chart's push once: it is asked again, and the release is made" publish
then_calls "$before_push,push,sleep 15,push,anonymous chart,tag v1.2.3" "release: after a wait, with the same file"
then_is "$made_up_chart:1.2.3" "$made_up:v1.2.3@$digest" "release: the chart is the one that was installed"

registry
echo 2 > "$STATE/push-fails"
expect 0 "Released \`v1.2.3\`" "release: the registry fails the push twice: the third is the last, and it is enough" publish
then_calls "$before_push,push,sleep 15,push,sleep 30,push,anonymous chart,tag v1.2.3" "release: after two waits"

registry
echo 3 > "$STATE/push-fails"
expect 1 "the registry did not take the chart build/publish/mobile-id-mock-1\\.2\\.3\\.tgz" "release: the registry fails the push three times: the job fails" publish
then_calls "$before_push,push,sleep 15,push,sleep 30,push" "release: after three pushes and no fourth, and nothing is asked for or tagged"
then_is "$made_up_chart:1.2.3" nothing "release: the registry has no chart"
then_is "$made_up:v1.2.3" nothing "release: and no image tag"

# The last step fails: the registry refuses the image tag. What is left is a chart without
# its image tag, as after a chart that is not public.
unreleased() {
    if grep -- 'Released' "$work/out"; then
        return 1
    fi
    echo "not called released"
}
registry
: > "$STATE/tag-fails"
expect 1 'DENIED' "release: the registry refuses the image tag: the job fails" publish
then_calls "$before_tag,tag v1.2.3" "release: as the last step"
then_is "$made_up:v1.2.3" nothing "release: there is no image tag, so no release"
then_is "$made_up_chart:1.2.3" "$made_up:v1.2.3@$digest" "release: the chart exists"
expect 0 'not called released' "release: and the output does not call it released" unreleased
rm "$STATE/tag-fails"
: > "$STATE/calls"
expect 0 "Released \`v1.2.4\`" "release: the next push takes the next number" publish
then_calls "$before_tag,tag v1.2.4" "release: and writes nothing of 1.2.3 again"
then_is "$made_up:v1.2.3" nothing "release: 1.2.3 stays a chart without an image tag"

# The registry answers that the tag was made, and has none.
registry
: > "$STATE/tag-lies"
expect 1 "$made_up:v1\\.2\\.3 has the digest '', not $digest" "release: the image tag is not there after the registry said it was made: the job fails" publish
expect 0 'not called released' "release: and the output does not call it released" unreleased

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

# A re-run of a run that released: nothing more.
registry
expect 0 "Released \`v1.2.3\`" "release: a first attempt releases" publish
: > "$STATE/calls"
expect 1 "a re-run publishes nothing" "release: and its re-run is refused" publish GITHUB_RUN_ATTEMPT=2
then_calls "" "release: having called nothing"
then_is "$made_up:v1.2.4" nothing "release: so one push is one version"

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
printf 'OK_FLOW=1\n' > "$sandbox/scripts/ok-flow.sh"
registry
expect 0 "Released \`v1.2.3\`" "switch: open again, the same push releases" publish

# Every run above, the ones that released and the ones that failed: none made a git tag, and
# the text of the script has nothing that could: no gh, no push, no tag, and no list of tags.
then_git_tags "" "git: after all of these runs the repository has no tag"
# writes_nothing_to_git FILE: fails, naming the lines, when FILE has such a line outside a comment.
writes_nothing_to_git() {
    if grep -v -E '^ *#' "$1" | grep -n -E '(^|[^A-Za-z_-])gh |git +(tag|push)|refs/tags|ls-remote|/git/refs|/releases'; then
        return 1
    fi
    echo "no gh, no push, no tag"
}
expect 0 'no gh, no push, no tag' "git: scripts/publish.sh calls no gh, pushes nothing, and neither makes nor lists a git tag" \
    writes_nothing_to_git scripts/publish.sh
# shellcheck disable=SC2016 # the text of a script, nothing is to expand
printf '%s\n' '# gh api in a comment is none' 'GH_TOKEN=$token gh api --method POST "repos/$GITHUB_REPOSITORY/git/refs" --raw-field "ref=refs/tags/$tag"' > "$work/publish-tags.sh"
expect 1 '^1:GH_TOKEN=' "git: and the check fails for a script that makes a tag through the API" writes_nothing_to_git "$work/publish-tags.sh"
printf '%s\n' 'git push origin v1.2.3' > "$work/publish-pushes.sh"
expect 1 '^1:git push' "git: or pushes one" writes_nothing_to_git "$work/publish-pushes.sh"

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
    [ "$permissions" = "actions: read,contents: read,issues: read,packages: write" ] \
        || { echo "release has the permissions '$permissions', not the four of publishing"; wrong=1; }
    [ "$wrong" = 0 ] || return 1
    echo "release waits for ci and e2e, runs for the first attempt of a push to main here, and has four permissions"
}
expect 0 '^release waits for ci and e2e' \
    "workflow: release needs ci and e2e, runs only here, for a push, on the first attempt, on main, and its token has packages to write and contents, actions and issues to read" \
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
expect 1 "release has the permissions 'actions: read,contents: read,id-token: write,issues: read,packages: write'" \
    "workflow: for one whose token may do more" release_job_holds "$work/publish-more.yml"
# A token that writes the repository could make a tag and a GitHub release.
sed 's/^\( *\)contents: read # the checkout.*$/\1contents: write/' .github/workflows/publish.yml > "$work/publish-writes.yml"
expect 1 "release has the permissions 'actions: read,contents: write,issues: read,packages: write'" \
    "workflow: for one whose token may write the repository" release_job_holds "$work/publish-writes.yml"
sed '/^ *actions: read /d' .github/workflows/publish.yml > "$work/publish-less.yml"
expect 1 "release has the permissions 'contents: read,issues: read,packages: write'" "workflow: and for one whose token may do less" release_job_holds "$work/publish-less.yml"
# No job of the workflow, and not the workflow itself, asks for a token that writes the repository.
repository_read_only() {
    if grep -v -E '^ *#' "$1" | grep -n -E 'contents: *write|permissions: *write-all'; then
        return 1
    fi
    echo "no token writes the repository"
}
expect 0 'no token writes the repository' "workflow: no job of publish.yml can write the repository" repository_read_only .github/workflows/publish.yml
expect 1 'contents: write' "workflow: and the check fails for one that can" repository_read_only "$work/publish-writes.yml"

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
