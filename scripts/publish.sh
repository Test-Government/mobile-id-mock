#!/bin/sh
# Publishing, the last step of the pipeline (.github/workflows/publish.yml, docs/pipeline.md).
# Never run by hand and never from a session: it needs the workflow's token and refuses any
# event but the first attempt of a push to main in Test-Government/mobile-id-mock.
#
#   sh scripts/publish.sh release   on a push to main, after `ci` and `e2e` passed for the commit
#
# A push to main that passes is a release: the script gives it the next version and publishes
# image and chart under it. A release is those two names in the registry. Nothing is written
# to the repository: no git tag, no GitHub release. The commit of a version is in the image
# (the label org.opencontainers.image.revision) and in the chart (the annotation of that name
# in its Chart.yaml), and the run's summary has the facts.
#
# Before anything is pushed, in this order:
#   1. the switch (scripts/ok-flow.sh). Closed: the script says so and ends well, having
#      published nothing;
#   2. the event: this repository, a push, first attempt, of main;
#   3. the DEMO gate (scripts/drift-gate.sh). Refused (its exit code 10): the script says why
#      and ends well, having published nothing, as with the switch: a DEMO that changed is no
#      defect of the commit. A gate that could not do its work (any other exit code) fails.
#
# Then, in this order, and a step that fails ends it:
#   a. the version. x.y is the file's (x.y.z-SNAPSHOT, scripts/version.sh); n is one more than
#      the highest patch number of x.y that an image tag vx.y.n or a chart x.y.n has, and at
#      least the file's z. The registry is listed for it, and nothing else is: a git tag is
#      no input. A number below the highest is never taken, used or not: a release is never
#      lower than one that exists, and a number that a failed run left something under, or
#      whose tag or chart somebody deleted since, is not used again;
#   b. the image is built once, for linux/amd64 and linux/arm64, and pushed BY DIGEST, without a
#      tag. A digest nobody knows is not a release: nothing looks for it;
#   c. the image is fetched by its digest without a login. Before the chart exists: a chart
#      that anybody can list is not to run an image that only a login can pull;
#   d. each platform of that digest is scanned;
#   e. the chart x.y.n is packaged, with image vx.y.n at that digest as its default and the
#      commit as an annotation, and that file is installed on kind (scripts/e2e.sh), where
#      the node pulls the digest from the registry;
#   f. the same file is pushed;
#   g. the chart is fetched without a login;
#   h. the digest gets the tag vx.y.n. This is the step that makes the release, and it is the
#      last: an image tag vx.y.n whose chart does not exist, or cannot be pulled, cannot come
#      about. The run's summary then says what was released.
#
# What is NOT here: no git tag and no GitHub release, so no call of `gh` and no write to the
# repository; no signature, no SBOM, no provenance attestation; no `latest` and no floating
# tag. An image tag or a chart version that exists is never written again:
# the number chosen is asked for by name once more before anything is built. "Exists" and
# "what is there" are asked strictly: only the registry's "there is no such manifest" counts as
# absent, and only its "there is no such repository" as an empty list.
#
# Needs GH_TOKEN (the job's token: contents: read, packages: write, actions: read,
# issues: read), GITHUB_ACTOR, GITHUB_REPOSITORY and Docker with buildx.
#
# GH_TOKEN is taken out of the environment before anything else runs, and given only to what
# asks GitHub or the registry with it: the DEMO gate in its own environment, the two logins
# on their standard input, the kind node's pull secret as a file. Nothing else this script
# starts has it in its environment: not the build, not the scan, not helm, crane, git or
# kind. What the logins wrote into the runner's Docker and Helm configuration is still there
# for them to read: the registry is what they are for.
set -eu
cd "$(dirname "$0")/.."

token=${GH_TOKEN:-}
unset GH_TOKEN

repository=test-government/mobile-id-mock
image=ghcr.io/test-government/mobile-id-mock
charts=oci://ghcr.io/test-government/charts
chart_name=mobile-id-mock
# The chart as a registry knows it: an OCI artifact whose tag is the chart's version.
chart_image=${charts#oci://}/$chart_name
platforms="linux/amd64 linux/arm64"
# The BuildKit that builds what is published, by version and digest: without it buildx starts
# whatever moby/buildkit:buildx-stable-1 is on the day. Renovate raises it (renovate.json).
buildkit=moby/buildkit:v0.35.1@sha256:baf6138eb8c37644800c7c913fba051e840ebb9ba13eaf92d92ef9a1712d0b4c
source_url=https://github.com/Test-Government/mobile-id-mock
out=build/publish

fail() {
    printf 'publish: FAILED: %s\n' "$*" >&2
    exit 1
}

step() {
    printf '\n== publish: %s\n' "$*"
}

# A line for the run's summary page, and for the log.
summary() {
    printf '%s\n' "$*"
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
        printf '%s\n\n' "$*" >> "$GITHUB_STEP_SUMMARY"
    fi
}

if [ $# -ne 1 ] || [ "$1" != release ]; then
    fail "usage: publish.sh release"
fi

# --- 1. the switch ---------------------------------------------------------------------------

. scripts/ok-flow.sh
if [ "$OK_FLOW" != 1 ]; then
    closed="publishing is CLOSED (OK_FLOW=0 in scripts/ok-flow.sh): the e2e run shows no OK flow with certificates of the test PKI, so nothing is published. README, \"What stands before a release\"."
    summary "Nothing was published: $closed"
    exit 0
fi

# --- 2. the event ----------------------------------------------------------------------------

step "the event"
[ "${GITHUB_ACTIONS:-}" = true ] || fail "this runs in the publishing workflow only"
# A fork has this workflow too. GitHub writes the name as its owner did; the comparison is not
# to depend on that.
[ "$(printf '%s' "${GITHUB_REPOSITORY:-}" | tr '[:upper:]' '[:lower:]')" = "$repository" ] \
    || fail "the repository is '${GITHUB_REPOSITORY:-}': only Test-Government/mobile-id-mock publishes"
[ "${GITHUB_EVENT_NAME:-}" = push ] || fail "the event is '${GITHUB_EVENT_NAME:-}': only a push publishes"
[ "${GITHUB_RUN_ATTEMPT:-}" = 1 ] || fail "this is attempt ${GITHUB_RUN_ATTEMPT:-?} of the run: a re-run publishes nothing. The next push to main releases"
[ -n "$token" ] || fail "GH_TOKEN is not set"
# On a line of its own: only so does a git that fails end the script.
changed=$(git status --porcelain)
[ -z "$changed" ] || fail "the working tree differs from the commit"
[ "${GITHUB_REF:-}" = refs/heads/main ] || fail "the ref is '${GITHUB_REF:-}': a release is a commit of main"
commit=$(git rev-parse HEAD)
# origin/main, for the DEMO gate.
git fetch --quiet origin main
printf 'release of %s\n' "$commit"
mkdir -p "$out"

# --- 3. the DEMO gate ------------------------------------------------------------------------

step "the DEMO gate"
gate=0
GH_TOKEN=$token sh scripts/drift-gate.sh > "$out/gate.log" 2>&1 || gate=$?
cat "$out/gate.log"
case $gate in
    0) ;;
    10)
        # The gate worked and the answer is no. Exit code and line together: an exit code 10
        # from anything else in that script is not a refusal.
        reason=$(sed -n 's/^drift-gate: REFUSED: //p' "$out/gate.log")
        [ -n "$reason" ] || fail "the DEMO gate ended with the exit code of a refusal and gave no reason: it did not work"
        summary "Nothing was published: the DEMO gate refused. $reason"
        summary "This commit is not released by this run or by a re-run of it: the next push to main that passes the gate releases main as it is then, this commit included (docs/pipeline.md, \"When DEMO drifts\")."
        exit 0
        ;;
    *) fail "the DEMO gate did not work (exit code $gate): nothing is known about DEMO, and nothing is published. This is a defect of the pipeline, not a refusal" ;;
esac

# --- the registry ----------------------------------------------------------------------------

step "log in to ghcr.io"
# In the runner's own Docker and Helm configuration, which ends with the job. An empty
# configuration beside it is what the checks "without a login" use, and a third directory
# holds the login the kind node pulls with.
anonymous=$(mktemp -d)
node_login=$(mktemp -d)
trap 'rm -rf "$anonymous" "$node_login"' EXIT
printf '%s' "$token" | docker login ghcr.io --username "${GITHUB_ACTOR:?}" --password-stdin
printf '%s' "$token" | helm registry login ghcr.io --username "$GITHUB_ACTOR" --password-stdin

# helm push, asked again when the registry fails it: ghcr.io has answered a push with
# 'failed to perform "Tag" on destination: … not found' for a chart it had just taken. The push
# is the same bytes under the same version each time.
push_chart() {
    for attempt in 1 2 3; do
        if helm push "$1" "$charts"; then
            return 0
        fi
        printf 'publish: helm push failed (attempt %s of 3)\n' "$attempt" >&2
        [ "$attempt" = 3 ] || sleep $((attempt * 15))
    done
    fail "the registry did not take the chart $1"
}

# remote_digest REFERENCE: the digest a tag or a digest has in the registry, with the login;
# nothing when the registry says there is no such manifest. "Never written twice" rests on
# this, so only that answer means absent: MANIFEST_UNKNOWN, NAME_UNKNOWN (no such package yet)
# or a plain 404. A registry that does not answer, refuses the login or answers anything else
# has not said "absent", and the script ends. Use it as `x=$(remote_digest …)`, alone on its
# line: only so does its failure end the script.
remote_digest() {
    if found=$(crane digest "$1" 2> "$out/crane.err"); then
        printf '%s\n' "$found" | grep -Eqx 'sha256:[a-f0-9]{64}' \
            || fail "the registry answered '$found' for $1, which is no digest"
        printf '%s\n' "$found"
    elif grep -Eq 'MANIFEST_UNKNOWN|NAME_UNKNOWN|unexpected status code 404' "$out/crane.err"; then
        :
    else
        fail "whether $1 exists could not be found out, and what cannot be found out is not absent: $(tr '\n' ' ' < "$out/crane.err")"
    fi
}

# remote_tags REPOSITORY: the tags of a repository of the registry, one per line, with the
# login; nothing when the registry says there is no such repository (NAME_UNKNOWN or a plain
# 404), which is what a package looks like before its first push. The choice of the version
# rests on this, so, as above, nothing else means "no tags". Use it alone on its line too.
remote_tags() {
    if crane ls "$1" > "$out/crane.tags" 2> "$out/crane.err"; then
        cat "$out/crane.tags"
    elif grep -Eq 'NAME_UNKNOWN|unexpected status code 404' "$out/crane.err"; then
        :
    else
        fail "the tags of $1 could not be listed, and a list that could not be had is not an empty one: $(tr '\n' ' ' < "$out/crane.err")"
    fi
}

# Whoever rolls this out pulls without a login. These two only answer; the caller decides.
anonymous_image() {
    DOCKER_CONFIG=$anonymous crane digest "$1" > /dev/null
}

anonymous_chart() {
    HELM_REGISTRY_CONFIG=$anonymous/helm-registry.json DOCKER_CONFIG=$anonymous \
        helm show chart "$charts/$chart_name" --version "$1" > /dev/null
}

# --- a. the version --------------------------------------------------------------------------

step "the version: one more than the highest that exists"
# The tags of the two packages, and nothing of the repository: a git tag takes no number. The
# chart's tags are its versions.
image_tags=$(remote_tags "$image")
chart_versions=$(remote_tags "$chart_image")
version=$(printf '%s\n' "$image_tags" "$chart_versions" | sh scripts/version.sh next)
tag=v$version
# Nothing is written twice: each name this run will write is asked for once more, by itself. A
# list that left one out would otherwise end in a tag that is moved or a chart that is replaced.
existing=$(remote_digest "$image:$tag")
[ -z "$existing" ] || fail "the image tag $tag exists ($existing), and the list of the image's tags did not lead past it"
existing=$(remote_digest "$chart_image:$version")
[ -z "$existing" ] || fail "the chart $version exists, and the list of the chart's versions did not lead past it"
printf 'version %s: no image tag %s, no chart %s, and none of a higher number in %s\n' \
    "$version" "$tag" "$version" "${version%.*}"

# --- b. to h. --------------------------------------------------------------------------------

step "build the image for $platforms and push it by digest, without a tag"
created=$(date -u +%Y-%m-%dT%H:%M:%SZ)
docker buildx create --name publish --driver docker-container --driver-opt "image=$buildkit" > /dev/null
# The runtime stage runs nothing, so linux/arm64 needs no emulation: it is the same jar on
# the arm64 base image.
docker buildx build --builder publish --platform "$(printf '%s' "$platforms" | tr ' ' ',')" \
    --provenance=false --sbom=false \
    --label "org.opencontainers.image.title=mobile-id-mock" \
    --label "org.opencontainers.image.description=Mock of SK's Mobile-ID REST API for tests" \
    --label "org.opencontainers.image.source=$source_url" \
    --label "org.opencontainers.image.url=$source_url" \
    --label "org.opencontainers.image.revision=$commit" \
    --label "org.opencontainers.image.version=$version" \
    --label "org.opencontainers.image.created=$created" \
    --label "org.opencontainers.image.licenses=MIT" \
    --output "type=image,name=$image,push-by-digest=true,name-canonical=true,push=true" \
    --metadata-file "$out/image.json" .
digest=$(jq --raw-output '."containerimage.digest" // ""' "$out/image.json")
printf '%s\n' "$digest" | grep -Eqx 'sha256:[a-f0-9]{64}' || fail "the build reported no digest: $(cat "$out/image.json")"
pushed=$(remote_digest "$image@$digest")
[ "$pushed" = "$digest" ] || fail "the registry does not have the digest $digest the build reported"

step "the image can be pulled without a login"
# Before the scan and the install, which take the time, and before the chart is pushed, which
# is what matters: a chart is listed by Helm and Renovate from the moment it is public.
anonymous_image "$image@$digest" \
    || fail "the image ($image) cannot be pulled without a login: a new package on ghcr.io may be private. An owner makes it public once (the package's settings on GitHub). No chart was pushed and nothing carries the number $version: the next push to main releases"

step "scan what was pushed, each platform"
for platform in $platforms; do
    sh scripts/image-scan.sh "registry:$image@$digest" "$platform"
done

step "package the chart $version, which runs $tag at that digest and names the commit"
sh scripts/chart-package.sh "$version" "$digest" "$commit" "$out"
package=$out/$chart_name-$version.tgz

step "install that package on kind (scripts/e2e.sh): the node pulls the digest"
# With the job's login, always: the install is not to depend on whether the package is
# public yet. That it is public is asked below, without a login.
(
    umask 077
    printf '%s:%s' "$GITHUB_ACTOR" "$token" \
        | jq --raw-input --slurp '{auths: {"ghcr.io": {auth: (. | @base64)}}}' > "$node_login/config.json"
)
E2E_CHART="$package" E2E_PULL_SECRET_FILE="$node_login/config.json" sh scripts/e2e.sh

step "push the chart $version: the file that was installed"
push_chart "$package"
pushed=$(remote_digest "$chart_image:$version")
[ -n "$pushed" ] || fail "the registry does not have the chart $version that was pushed"

step "the chart can be pulled without a login"
anonymous_chart "$version" \
    || fail "the chart ($chart_image) cannot be pulled without a login: a new package on ghcr.io may be private. An owner makes it public once (the package's settings on GitHub). The chart $version stays in the registry and is no release: its number is not used again, and the next push to main releases"

step "tag the digest $tag: the release"
# The last write, and the one that makes $version a release: chart and image exist and can be
# pulled by anybody. Whatever fails before this line leaves no image tag $tag.
crane tag "$image@$digest" "$tag"
tagged=$(remote_digest "$image:$tag")
[ "$tagged" = "$digest" ] || fail "$image:$tag has the digest '$tagged', not $digest"

# The record on GitHub's side: the run's summary. The commit is in the image's label and in
# the chart's annotation as well, where it stays when the run is gone.
# shellcheck disable=SC2016 # the backticks are Markdown's, nothing is to expand
{
    printf 'Released `%s` of `%s`:\n\n' "$tag" "$commit"
    printf '| | |\n|---|---|\n'
    printf '| Image | `%s:%s@%s` (%s), each platform scanned |\n' "$image" "$tag" "$digest" "$platforms"
    printf '| Chart | `%s/%s` version `%s`, which runs that digest and was installed on kind as that file: `helm install mid %s/%s --version %s --set pki.baseUrl=…` |\n' \
        "$charts" "$chart_name" "$version" "$charts" "$chart_name" "$version"
    printf '| Commit | [`%s`](%s/commit/%s), the label `org.opencontainers.image.revision` of the image and the annotation of that name in the chart |\n' \
        "$commit" "$source_url" "$commit"
    printf '| DEMO | compared with the fixtures of this commit: %s |\n\n' "$(cat src/main/resources/demo-version.txt)"
    printf 'The version is these two names in the registry: nothing was written to the repository, and no GitHub release was made. Known gaps and differences: the README at that commit.\n'
} > "$out/release.md"
cat "$out/release.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    cat "$out/release.md" >> "$GITHUB_STEP_SUMMARY"
fi
