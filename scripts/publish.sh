#!/bin/sh
# Publishing, the last step of the pipeline (.github/workflows/publish.yml, docs/pipeline.md).
# Never run by hand and never from a session: it needs the workflow's token and refuses any
# event but the first attempt of a push to main in Test-Government/mobile-id-mock.
#
#   sh scripts/publish.sh release   on a push to main, after `ci` and `e2e` passed for the commit
#
# A push to main that passes is a release: the script gives it the next version, publishes
# image and chart under it, makes the git tag and the GitHub release.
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
#      the highest patch number of x.y that a git tag vx.y.n, an image tag vx.y.n or a chart
#      x.y.n has, and at least the file's z. The repository and the registry are listed for
#      it. A number below the highest is never taken, used or not: a release is never lower
#      than one that exists, and a number that a failed run left something under, or whose
#      tag or chart somebody deleted since, is not used again;
#   b. the image is built once, for linux/amd64 and linux/arm64, and pushed BY DIGEST, without a
#      tag. A digest nobody knows is not a release: nothing looks for it;
#   c. the image is fetched by its digest without a login. Before the chart exists: a chart
#      that anybody can list is not to run an image that only a login can pull;
#   d. each platform of that digest is scanned;
#   e. the chart x.y.n is packaged, with image vx.y.n at that digest as its default, and that
#      file is installed on kind (scripts/e2e.sh), where the node pulls the digest from the
#      registry;
#   f. the same file is pushed;
#   g. the chart is fetched without a login;
#   h. the digest gets the tag vx.y.n;
#   i. the git tag vx.y.n is made on the commit, through GitHub's API. Only now: a git tag
#      whose image or chart does not exist cannot come about;
#   j. the GitHub release vx.y.n is published, with the facts and GitHub's generated notes.
#
# What is NOT here: no signature, no SBOM, no provenance attestation; no `latest` and no
# floating tag. An image tag, a chart version or a git tag that exists is never written again:
# the number chosen is asked for by name once more before anything is built. "Exists" and
# "what is there" are asked strictly: only the registry's "there is no such manifest" counts as
# absent, and only its "there is no such repository" as an empty list.
#
# Needs GH_TOKEN (the job's token: contents: write, packages: write, actions: read,
# issues: read), GITHUB_ACTOR, GITHUB_REPOSITORY and Docker with buildx.
#
# GH_TOKEN is taken out of the environment before anything else runs, and given only to what
# asks GitHub or the registry with it: the DEMO gate, `gh api` (the git tag) and
# `gh release create` in their own environment, the two logins on their standard input, the
# kind node's pull secret as a file. Nothing else this script starts has it in its
# environment: not the build, not the scan, not helm, crane, git or kind. What the logins wrote
# into the runner's Docker and Helm configuration is still there for them to read: the
# registry is what they are for.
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
# What the git tag of release x.y.n is called: this, then x.y.n. The image's tag is vx.y.n
# whatever stands here.
git_tag_prefix=v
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
# The git tags as the repository has them now, not as the checkout does, and the tags of the
# two packages. The chart's tags are its versions.
git ls-remote --tags --refs origin "refs/tags/$git_tag_prefix*" > "$out/git-tags.txt"
git_tags=$(while read -r _ ref; do printf '%s\n' "${ref#"refs/tags/$git_tag_prefix"}"; done < "$out/git-tags.txt")
image_tags=$(remote_tags "$image")
chart_versions=$(remote_tags "$chart_image")
version=$(printf '%s\n' "$git_tags" "$image_tags" "$chart_versions" | sh scripts/version.sh next)
tag=v$version
git_tag=$git_tag_prefix$version
# Nothing is written twice: each name this run will write is asked for once more, by itself. A
# list that left one out would otherwise end in a tag that is moved or a chart that is replaced.
git ls-remote --tags --refs origin "refs/tags/$git_tag" > "$out/git-tag.txt"
[ ! -s "$out/git-tag.txt" ] || fail "the git tag $git_tag exists, and the list of tags did not lead past it"
existing=$(remote_digest "$image:$tag")
[ -z "$existing" ] || fail "the image tag $tag exists ($existing), and the list of the image's tags did not lead past it"
existing=$(remote_digest "$chart_image:$version")
[ -z "$existing" ] || fail "the chart $version exists, and the list of the chart's versions did not lead past it"
printf 'version %s: no git tag %s, no image tag %s, no chart %s, and none of a higher number in %s\n' \
    "$version" "$git_tag" "$tag" "$version" "${version%.*}"

# --- b. to j. --------------------------------------------------------------------------------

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

step "package the chart $version, which runs $tag at that digest"
sh scripts/chart-package.sh "$version" "$digest" "$out"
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

step "tag the digest $tag"
crane tag "$image@$digest" "$tag"
tagged=$(remote_digest "$image:$tag")
[ "$tagged" = "$digest" ] || fail "$image:$tag has the digest '$tagged', not $digest"

step "the git tag $git_tag on $commit"
# Through the API, with the job's token: the checkout has no credential to push with. GitHub
# refuses a reference that exists, so this cannot move a tag. --raw-field: both values are
# text, whatever they look like.
GH_TOKEN=$token gh api --method POST "repos/${GITHUB_REPOSITORY:?}/git/refs" \
    --raw-field "ref=refs/tags/$git_tag" --raw-field "sha=$commit" --silent
git ls-remote --tags --refs origin "refs/tags/$git_tag" > "$out/git-tag.txt"
[ "$(cut -f 1 "$out/git-tag.txt")" = "$commit" ] \
    || fail "the repository's tag $git_tag is '$(cut -f 1 "$out/git-tag.txt")', not $commit"

step "the GitHub release $git_tag"
# shellcheck disable=SC2016 # the backticks are Markdown's, nothing is to expand
{
    printf '| | |\n|---|---|\n'
    printf '| Image | `%s:%s@%s` (%s) |\n' "$image" "$tag" "$digest" "$platforms"
    printf '| Chart | `helm install mid %s/%s --version %s --set pki.baseUrl=…` |\n' "$charts" "$chart_name" "$version"
    printf '| Commit | %s |\n' "$commit"
    printf '| DEMO | compared with the fixtures of this commit: %s |\n\n' "$(cat src/main/resources/demo-version.txt)"
    printf 'Known gaps and differences: the README at this tag.\n'
} > "$out/release-notes.md"
# Published at once, not a draft. GitHub puts its generated notes, the pull requests merged
# since the release before, after the text of the file. A failure here leaves image, chart and
# git tag without a release: docs/releasing.md, "When a release fails", has the repair.
GH_TOKEN=$token gh release create "$git_tag" --repo "$GITHUB_REPOSITORY" --verify-tag --generate-notes \
    --title "mobile-id-mock $version" --notes-file "$out/release-notes.md" \
    || fail "the GitHub release $git_tag was not made. Image, chart and git tag of $version exist: an owner makes the release by hand (docs/releasing.md, \"When a release fails\")"

summary "Released \`$git_tag\` of \`$commit\`:"
summary "- image \`$image:$tag@$digest\` ($platforms), each platform scanned"
summary "- chart \`$charts/$chart_name\` version \`$version\`, which runs that digest and was installed on kind as that file"
summary "- the git tag \`$git_tag\` and the GitHub release of that name"
