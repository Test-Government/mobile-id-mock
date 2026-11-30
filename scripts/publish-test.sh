#!/bin/sh
# Tests of what can be tested of publishing without a registry, part of `devbox run ci`: the
# versions (scripts/version.sh), the switch (scripts/ok-flow.sh) as the repository has it and
# both ways in a made-up repository, and the order and the refusals of scripts/publish.sh
# itself, there, with stand-ins for docker, crane, helm, gh and the scripts it calls.
# Last, three looks at text: no test input for the DEMO gate in publish.sh or a workflow, no
# cache in the workflows' own jobs, and in scripts/e2e.sh no Gradle call where E2E_CHART is set.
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

expect 0 '^[0-9]+\.[0-9]+\.[0-9]+(-SNAPSHOT)?$' "version: the project's version is x.y.z or x.y.z-SNAPSHOT" sh scripts/version.sh project
expect 0 "^$base-dev\.[0-9]{14}\.g[0-9a-f]{7}\$" "version: a build of main is x.y.z-dev.<time>.g<commit>" sh scripts/version.sh dev
expect 0 '^sha-[0-9a-f]{7}$' "version: its image tag is sha-<commit>" sh scripts/version.sh candidate-tag
expect 1 "the tag has to be v$base|has the version without -SNAPSHOT" "version: a tag of another version releases nothing" sh scripts/version.sh release v999.0.0
expect 1 'usage' "version: a tag is required for a release" sh scripts/version.sh release
case $project in
    *-SNAPSHOT)
        expect 1 'has the version without -SNAPSHOT' "version: a -SNAPSHOT commit cannot be released" sh scripts/version.sh release "v$base"
        ;;
    *)
        expect 0 "^$base\$" "version: the tag of this commit's version releases it" sh scripts/version.sh release "v$base"
        ;;
esac

. scripts/ok-flow.sh
case $OK_FLOW in
    0)
        expect 0 'Nothing was published: publishing is CLOSED' "publish: closed, a candidate publishes nothing and ends well" \
            env -u GITHUB_STEP_SUMMARY sh scripts/publish.sh candidate
        expect 1 'publishing is CLOSED.*A tag cannot release' "publish: closed, a tag fails" \
            env -u GITHUB_STEP_SUMMARY sh scripts/publish.sh release
        ;;
    1)
        expect 1 'this runs in the publishing workflow only' "publish: open, and refused outside the workflow" \
            env -u GITHUB_ACTIONS -u GITHUB_STEP_SUMMARY sh scripts/publish.sh candidate
        ;;
    *)
        printf 'FAILED: OK_FLOW in scripts/ok-flow.sh is "%s", neither 0 nor 1\n' "$OK_FLOW"
        failures=$((failures + 1))
        ;;
esac
expect 1 'usage' "publish: a mode is required" sh scripts/publish.sh

# --- scripts/publish.sh with the switch open ------------------------------------------------
#
# A made-up repository: this publish.sh and version.sh, the switch set to 1, and stand-ins for
# everything publish.sh calls. The stand-ins keep a registry as files under $STATE/refs and
# write every call to $STATE/calls, so that a test can say what was done and in which order.
# Each stand-in that finds GH_TOKEN in its environment says so in $STATE/token.
# Nothing here reaches a registry, a cluster or GitHub.

sandbox=$work/repo
STATE=$work/state
export STATE
mkdir -p "$sandbox/scripts" "$sandbox/src/main/resources" "$work/bin"
cp scripts/publish.sh scripts/version.sh "$sandbox/scripts/"
printf 'OK_FLOW=1\n' > "$sandbox/scripts/ok-flow.sh"
printf 'version = "1.2.3"\n' > "$sandbox/build.gradle.kts"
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
# VERSION TAG DIGEST OUT_DIR: the "package" is a text file that says which image it runs.
echo "chart-package $1 '$2' $3" >> "$STATE/calls"
[ -z "${GH_TOKEN:-}" ] || echo "chart-package" >> "$STATE/token"
mkdir -p "$4"
echo "ghcr.io/test-government/mobile-id-mock:${2:-v$1}@$3" > "$4/mobile-id-mock-$1.tgz"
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
    "crane tag") echo "${2##*@}" > "$STATE/refs/$(key "${2%%@*}:$3")" ;;
    "helm push")
        version=$(basename "$2" .tgz)
        version=${version#mobile-id-mock-}
        cp "$2" "$STATE/refs/$(key "ghcr.io/test-government/charts/mobile-id-mock:$version")"
        ;;
    "helm show")
        [ ! -f "$STATE/chart-private" ] || { echo "Error: unauthorized" >&2; exit 1; }
        [ -f "$STATE/refs/$(key "ghcr.io/test-government/charts/mobile-id-mock:$5")" ]
        ;;
    "helm template")
        chart=$STATE/refs/$(key "ghcr.io/test-government/charts/mobile-id-mock:$5")
        [ -f "$chart" ] || { echo "Error: not found" >&2; exit 1; }
        printf 'kind: Deployment\n          image: %s\n' "$(cat "$chart")"
        ;;
    "gh release") ;;
    *) echo "stand-in: unexpected: $tool $*" >&2; exit 64 ;;
esac
STAND_IN
chmod +x "$work/bin/stand-in"
for tool in docker crane helm gh; do
    ln -s stand-in "$work/bin/$tool"
done

git init --quiet --bare --initial-branch main "$work/origin.git"
git -C "$sandbox" init --quiet --initial-branch main
git -C "$sandbox" add .
git -C "$sandbox" -c user.name=test -c user.email=test@example.invalid commit --quiet --message 'a made-up commit'
git -C "$sandbox" remote add origin "$work/origin.git"
git -C "$sandbox" push --quiet origin main

made_up=ghcr.io/test-government/mobile-id-mock
made_up_chart=ghcr.io/test-government/charts/mobile-id-mock
digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
another=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
short=$(git -C "$sandbox" rev-parse HEAD | cut -c 1-7)
dev=$(sh "$sandbox/scripts/version.sh" dev)

# registry: an empty one. has REFERENCE CONTENT: something in it.
registry() {
    rm -rf "$STATE"
    mkdir -p "$STATE/refs"
    : > "$STATE/calls"
    : > "$STATE/token"
}

has() {
    printf '%s\n' "$2" > "$STATE/refs/$(printf '%s' "$1" | tr '/:@' '___')"
}

# publish MODE NAME=VALUE...: the made-up publish.sh in the workflow's environment, changed as given.
publish() {
    publish_mode=$1
    shift
    case $publish_mode in
        candidate) ref=refs/heads/main ;;
        *) ref=refs/tags/v1.2.3 ;;
    esac
    env -u GITHUB_STEP_SUMMARY -u DOCKER_CONFIG PATH="$work/bin:$PATH" GITHUB_ACTIONS=true GITHUB_EVENT_NAME=push \
        GITHUB_RUN_ATTEMPT=1 GITHUB_REPOSITORY=Test-Government/mobile-id-mock GITHUB_REF=$ref GITHUB_ACTOR=somebody \
        GH_TOKEN=made-up-token "$@" sh "$sandbox/scripts/publish.sh" "$publish_mode"
}

# The calls that matter, one per line, in the order they were made.
calls() {
    sed -n -e 's/^\(drift-gate\)$/\1/p' -e 's/^docker \(login\) .*/\1/p' -e 's/^docker buildx \(build\) .*/\1/p' \
        -e 's/^image-scan .* \(linux\/[a-z0-9]*\)$/scan \1/p' -e 's/^\(chart-package\) .*/\1/p' -e 's/^\(e2e\) .*/\1/p' \
        -e 's/^helm \(push\) .*/\1/p' -e 's/^anonymous crane digest .*/anonymous image/p' -e 's/^anonymous helm show .*/anonymous chart/p' \
        -e 's/^crane \(tag\) .* \(.*\)$/\1 \2/p' -e 's/^gh \(release\) .*/\1/p' "$STATE/calls" | tr '\n' ',' | sed 's/,$//'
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

full_candidate="drift-gate,login,build,scan linux/amd64,scan linux/arm64,chart-package,e2e,push,anonymous image,anonymous chart,tag sha-$short"

registry
expect 0 "Published a candidate" "candidate: published" publish candidate
then_calls "$full_candidate" "candidate: gate, build by digest, scan both platforms, package, install, push the chart, ask without a login, and the tag LAST"
expect 0 "^e2e chart=mobile-id-mock-$dev.tgz runs=$made_up:sha-$short@$digest login=somebody:made-up-token\$" \
    "candidate: what is installed is the package that is pushed, it runs the pushed digest, and the node gets the job's login" \
    cat "$STATE/calls"
expect 0 ' --driver-opt image=moby/buildkit:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[a-f0-9]{64}( |$)' \
    "candidate: the builder is a BuildKit named by version and digest" grep -- '^docker buildx create' "$STATE/calls"
expect 0 'push-by-digest=true' "candidate: the build pushes by digest and names no tag" grep -- '^docker buildx build' "$STATE/calls"
untagged() {
    if grep -E -- '^docker buildx build.* (--tag|-t) ' "$STATE/calls"; then
        return 1
    fi
    echo "no tag"
}
expect 0 'no tag' "candidate: the build is given no tag" untagged
then_token "drift-gate" "candidate: the token is in the environment of the DEMO gate and of nothing else: not the build, the scan, the install, helm or crane"
expect 0 "^$digest\$" "candidate: the tag is on the digest that was built" cat "$STATE/refs/$(printf '%s' "$made_up:sha-$short" | tr '/:@' '___')"

registry
: > "$STATE/e2e-fails"
expect 1 '.' "candidate: the install on kind fails" publish candidate
then_calls "drift-gate,login,build,scan linux/amd64,scan linux/arm64,chart-package,e2e" "candidate: then no chart is pushed and no tag is written"

registry
: > "$STATE/scan-fails"
expect 1 '.' "candidate: the scan fails" publish candidate
then_calls "drift-gate,login,build,scan linux/amd64" "candidate: then nothing is installed, pushed or tagged"

registry
: > "$STATE/image-private"
: > "$STATE/chart-private"
expect 1 "cannot be pulled without a login: the image \\($made_up\\); the chart \\($made_up_chart\\);" \
    "candidate: both packages private: one failure names both" publish candidate
then_calls "drift-gate,login,build,scan linux/amd64,scan linux/arm64,chart-package,e2e,push,anonymous image,anonymous chart" \
    "candidate: both packages were pushed and asked for, and no tag is written"

registry
: > "$STATE/chart-private"
expect 1 "cannot be pulled without a login: the chart \\($made_up_chart\\);" "candidate: only the chart private" publish candidate
then_calls "drift-gate,login,build,scan linux/amd64,scan linux/arm64,chart-package,e2e,push,anonymous image,anonymous chart" \
    "candidate: no tag is written"

registry
has "$made_up:sha-$short" "$another"
expect 1 "sha-$short exists already.*a tag is never written twice" "candidate: the tag exists" publish candidate
then_calls "drift-gate,login" "candidate: then nothing is built"

registry
has "$made_up_chart:$dev" x
expect 1 "chart $dev exists already" "candidate: the chart version exists" publish candidate
then_calls "drift-gate,login" "candidate: then nothing is built"

for answer in 'unexpected status code 503 Service Unavailable' 'DENIED: denied' 'UNAUTHORIZED: authentication required' 'TOOMANYREQUESTS: rate limited'; do
    registry
    printf '%s\n' "$answer" > "$STATE/registry-answers"
    expect 1 "could not be found out, and what cannot be found out is not absent.*$answer" \
        "candidate: the registry answers '$answer': that is not 'absent'" publish candidate
    then_calls "drift-gate,login" "candidate: then nothing is built"
done

for answer in 'NAME_UNKNOWN: repository name not known to registry' 'unexpected status code 404 Not Found (HEAD responses have no body, use GET for details)'; do
    registry
    printf '%s\n' "$answer" > "$STATE/registry-answers"
    expect 1 "the registry does not have the digest" "candidate: the registry answers '$answer': absent, and the build goes on" publish candidate
    then_calls "drift-gate,login,build" "candidate: as far as the registry lets it"
done

registry
expect 0 "Nothing was published: the DEMO gate refused. the newest verdict is 'drift'." \
    "candidate: the gate refuses: the job ends well and says that nothing was published" publish candidate STUB_GATE=refused
then_calls "drift-gate" "candidate: and it did not log in"

registry
expect 1 "the DEMO gate did not work \\(exit code 1\\)" "candidate: the gate fails: the job fails" publish candidate STUB_GATE=failed
then_calls "drift-gate" "candidate: and it did not log in"

registry
expect 1 "gave no reason: it did not work" "candidate: a refusal's exit code without a refusal is a gate that failed" publish candidate STUB_GATE=ten
then_calls "drift-gate" "candidate: and it did not log in"

registry
expect 1 "only Test-Government/mobile-id-mock publishes" "candidate: refused in a fork" publish candidate GITHUB_REPOSITORY=somebody/mobile-id-mock
expect 1 "only a push publishes" "candidate: refused for an event that is no push" publish candidate GITHUB_EVENT_NAME=workflow_dispatch
expect 1 "a re-run publishes nothing" "candidate: refused on a second attempt" publish candidate GITHUB_RUN_ATTEMPT=2
expect 1 "a candidate is a commit of main" "candidate: refused on a branch" publish candidate GITHUB_REF=refs/heads/feature
expect 1 "this runs in the publishing workflow only" "candidate: refused outside a workflow" publish candidate GITHUB_ACTIONS=
then_calls "" "candidate: and none of these got as far as the gate"

# The switch closed, whatever scripts/ok-flow.sh of this repository says today: the made-up
# repository's file says 0 for these cases, and 1 again after them.
printf 'OK_FLOW=0\n' > "$sandbox/scripts/ok-flow.sh"
registry
expect 0 'Nothing was published: publishing is CLOSED \(OK_FLOW=0' "switch: closed, a candidate publishes nothing and ends well" publish candidate
then_calls "" "switch: closed, a candidate does not get as far as the gate or the registry"
candidate_exists() {
    registry
    has "$made_up@$digest" "$digest"
    has "$made_up:sha-$short" "$digest"
    has "$made_up_chart:$dev" "$made_up:sha-$short@${1:-$digest}"
}
candidate_exists
expect 1 'publishing is CLOSED.*A tag cannot release' "switch: closed, a tag fails, though its candidate exists" publish release
then_calls "" "switch: closed, a release does not get as far as the gate or the registry"
printf 'OK_FLOW=2\n' > "$sandbox/scripts/ok-flow.sh"
registry
expect 0 'Nothing was published: publishing is CLOSED' "switch: any value but 1 is closed" publish candidate
then_calls "" "switch: and nothing is called"
printf 'OK_FLOW=1\n' > "$sandbox/scripts/ok-flow.sh"
registry
expect 0 "Published a candidate" "switch: open again, the same push publishes" publish candidate

# A release. The candidate it needs (candidate_exists): the tag sha-<commit> and the chart of
# the same commit.
candidate_exists
expect 0 "Released \`v1.2.3\`" "release: released" publish release
then_calls "drift-gate,login,scan linux/amd64,scan linux/arm64,tag v1.2.3,anonymous image,chart-package,push,anonymous chart,release" \
    "release: nothing is built: the candidate's digest is scanned and tagged, chart x.y.z pushed, the release drafted"
then_token "drift-gate,gh release" "release: the token is in the environment of the DEMO gate and of gh, which drafts the release, and of nothing else"
expect 0 "^chart-package 1.2.3 '' $digest\$" "release: chart x.y.z runs the candidate's digest" cat "$STATE/calls"

registry
expect 1 "has no candidate" "release: no tag sha-<commit>: refused" publish release
then_calls "drift-gate,login" "release: and nothing is written"

registry
has "$made_up:sha-$short" "$digest"
expect 1 "the chart $dev, the candidate's, could not be fetched" "release: the tag sha-<commit> without the candidate's chart: refused" publish release
then_calls "drift-gate,login" "release: and nothing is written"

candidate_exists "$another"
expect 1 "the two are not one candidate" "release: the candidate's chart runs another digest than the tag has: refused" publish release
then_calls "drift-gate,login" "release: and nothing is written"

candidate_exists
has "$made_up:v1.2.3" "$another"
expect 1 "v1.2.3 exists already.*a release is never written twice" "release: the image tag exists" publish release
then_calls "drift-gate,login" "release: and nothing is written"

candidate_exists
has "$made_up_chart:1.2.3" x
expect 1 "chart 1.2.3 exists already" "release: the chart exists" publish release
then_calls "drift-gate,login" "release: and nothing is written"

candidate_exists
printf 'unexpected status code 500 Internal Server Error\n' > "$STATE/registry-answers"
expect 1 "could not be found out" "release: a registry that does not say: refused" publish release
then_calls "drift-gate,login" "release: and nothing is written"

candidate_exists
expect 1 "the DEMO gate refused: the newest verdict is 'drift'. A tag cannot release while it does" "release: the gate refuses: the job fails" publish release STUB_GATE=refused
then_calls "drift-gate" "release: and it did not log in"
expect 1 "only Test-Government/mobile-id-mock publishes" "release: refused in a fork" publish release GITHUB_REPOSITORY=somebody/mobile-id-mock
expect 1 "a re-run publishes nothing" "release: refused on a second attempt" publish release GITHUB_RUN_ATTEMPT=2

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

expect 0 '^4 use\(s\) of devbox-install-action, all with devbox [0-9.]+ and one checksum$' \
    "workflows: the same jobs install devbox by one version and the checksum of its binary" \
    pinned .github/workflows/publish.yml .github/workflows/demo-drift.yml
sed '/^ *sha256-checksum:/d' .github/workflows/publish.yml > "$work/publish-no-checksum.yml"
expect 1 'publish-no-checksum.yml: the use of devbox-install-action at line [0-9]+ lacks' \
    "workflows: and the check fails for a use without the checksum" pinned "$work/publish-no-checksum.yml"
sed 's/^\( *devbox-version:\) .*/\1 0.0.1/' .github/workflows/demo-drift.yml > "$work/demo-drift-other.yml"
expect 1 'name 2 different pairs of version and checksum' \
    "workflows: or when one workflow is raised and the other is not" pinned .github/workflows/publish.yml "$work/demo-drift-other.yml"

expect 0 '^4 use\(s\) of devbox-install-action, none with a cache$' \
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
