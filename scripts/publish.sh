#!/bin/sh
# Publishing, the last step of the pipeline (.github/workflows/publish.yml, docs/pipeline.md).
# Never run by hand and never from a session: it needs the workflow's token and refuses any
# event but the first attempt of a push in Test-Government/mobile-id-mock.
#
#   sh scripts/publish.sh candidate   on a push to main, after `ci` and `e2e` passed for the commit
#   sh scripts/publish.sh release     on an owner's tag vx.y.z
#
# Before anything is pushed, in this order:
#   1. the switch (scripts/ok-flow.sh). Closed: `candidate` says so and ends well, having
#      published nothing; `release` fails, because a tag asked for a release there cannot be;
#   2. the event: this repository, a push, first attempt, of main or of a tag v*, and for a tag:
#      on main, and equal to the version (scripts/version.sh);
#   3. the DEMO gate (scripts/drift-gate.sh). Refused (its exit code 10): `candidate` says why
#      and ends well, having published nothing, as with the switch: a DEMO that changed is no
#      defect of the commit. `release` fails. A gate that could not do its work (any other exit
#      code) fails both.
#
# A candidate, in this order, and a step that fails ends it:
#   a. the tag sha-<commit> and the chart x.y.z-dev.… must not exist;
#   b. the image is built once, for linux/amd64 and linux/arm64, and pushed BY DIGEST, without a
#      tag. A digest nobody knows is not a candidate: nothing looks for it;
#   c. each platform of that digest is scanned;
#   d. the chart x.y.z-dev.… is packaged with that digest as its default image, and that file
#      is installed on kind (scripts/e2e.sh), where the node pulls the digest from the registry;
#   e. the same file is pushed;
#   f. image and chart are fetched without a login. Both are tried before either fails the job,
#      so that one failed run names every package an owner has to make public;
#   g. LAST, the digest gets the tag sha-<commit>. That tag is what says "this commit has a
#      candidate": it exists only when everything above passed.
#
# A release builds nothing. It takes the digest under sha-<commit> of the tagged commit, holds
# it to the candidate's chart (the chart x.y.z-dev.… of that commit has to exist and to run that
# digest), scans it again, tags it vx.y.z, pushes the chart x.y.z and drafts the GitHub release.
#
# What is NOT here: no signature, no SBOM, no provenance attestation; no `latest` and no
# floating tag. An image tag or a chart version that exists is never written again, and
# "exists" is asked strictly: only the registry's "there is no such manifest" counts as absent.
#
# Needs GH_TOKEN (the job's token: packages: write, actions: read, issues: read; for a release
# also contents: write), GITHUB_ACTOR, GITHUB_REPOSITORY and Docker with buildx.
#
# GH_TOKEN is taken out of the environment before anything else runs, and given only to what
# asks GitHub or the registry with it: the DEMO gate and `gh release create` in their own
# environment, the two logins on their standard input, the kind node's pull secret as a file.
# Nothing else this script starts has it in its environment: not the build, not the scan, not
# helm, crane or kind. What the logins wrote into the runner's Docker and Helm configuration
# is still there for them to read: the registry is what they are for.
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

mode=${1:-}
case $mode in
    candidate | release) ;;
    *) fail "usage: publish.sh candidate | release" ;;
esac

# --- 1. the switch ---------------------------------------------------------------------------

. scripts/ok-flow.sh
if [ "$OK_FLOW" != 1 ]; then
    closed="publishing is CLOSED (OK_FLOW=0 in scripts/ok-flow.sh): the e2e run shows no OK flow with certificates of the test PKI, so nothing is published. README, \"Nothing is published yet\"."
    if [ "$mode" = release ]; then
        fail "$closed A tag cannot release while it is."
    fi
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
[ "${GITHUB_RUN_ATTEMPT:-}" = 1 ] || fail "this is attempt ${GITHUB_RUN_ATTEMPT:-?} of the run: a re-run publishes nothing. Push a new commit, or tag the next version"
[ -n "$token" ] || fail "GH_TOKEN is not set"
[ -z "$(git status --porcelain)" ] || fail "the working tree differs from the commit"
commit=$(git rev-parse HEAD)
candidate_tag=$(sh scripts/version.sh candidate-tag)
git fetch --quiet --tags origin main
case $mode in
    candidate)
        [ "${GITHUB_REF:-}" = refs/heads/main ] || fail "the ref is '${GITHUB_REF:-}': a candidate is a commit of main"
        project=$(sh scripts/version.sh project)
        version=$(sh scripts/version.sh dev)
        # A release commit is followed by the commit that sets the next -SNAPSHOT. Without it
        # this build's version x.y.z-dev.… would sort below a release that exists.
        base=${project%-SNAPSHOT}
        if released=$(git rev-parse --quiet --verify "refs/tags/v$base^{commit}"); then
            [ "$released" = "$commit" ] \
                || fail "v$base is released and main still has the version $project: set the next x.y.z-SNAPSHOT (docs/releasing.md)"
        fi
        ;;
    release)
        tag=${GITHUB_REF#refs/tags/}
        [ "refs/tags/$tag" = "${GITHUB_REF:-}" ] || fail "the ref is '${GITHUB_REF:-}': a release is a tag"
        version=$(sh scripts/version.sh release "$tag")
        git merge-base --is-ancestor "$commit" origin/main \
            || fail "the tag $tag is on $commit, which is not a commit of main"
        ;;
esac
printf '%s of %s, version %s\n' "$mode" "$commit" "$version"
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
        if [ "$mode" = release ]; then
            fail "the DEMO gate refused: $reason A tag cannot release while it does."
        fi
        summary "Nothing was published: the DEMO gate refused. $reason"
        summary "This commit has no candidate and will not get one: a later push to main publishes, once the gate passes (docs/pipeline.md, \"When DEMO drifts\")."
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

# remote_digest REFERENCE: the digest a tag or a digest has in the registry, with the login;
# nothing when the registry says there is no such manifest. "Never written twice" rests on
# this, so only that answer means absent: MANIFEST_UNKNOWN, NAME_UNKNOWN (no such package yet)
# or a plain 404. A registry that does not answer, refuses the login or answers anything else
# has not said "absent", and the script ends. Use it as `x=$(remote_digest …)`, alone on its
# line: only so does its failure end the script.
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

# Whoever rolls this out pulls without a login. These two only answer; the caller decides.
anonymous_image() {
    DOCKER_CONFIG=$anonymous crane digest "$1" > /dev/null
}

anonymous_chart() {
    HELM_REGISTRY_CONFIG=$anonymous/helm-registry.json DOCKER_CONFIG=$anonymous \
        helm show chart "$charts/$chart_name" --version "$1" > /dev/null
}

scan() {
    for platform in $platforms; do
        sh scripts/image-scan.sh "registry:$image@$digest" "$platform"
    done
}

if [ "$mode" = candidate ]; then
    # --- candidate ---------------------------------------------------------------------------

    step "nothing of this commit is published yet"
    existing=$(remote_digest "$image:$candidate_tag")
    [ -z "$existing" ] || fail "$image:$candidate_tag exists already, with the digest $existing: a tag is never written twice"
    existing=$(remote_digest "$chart_image:$version")
    [ -z "$existing" ] || fail "chart $version exists already: a version is never written twice"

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

    step "scan what was pushed, each platform"
    scan

    step "package the chart $version, which runs that digest"
    sh scripts/chart-package.sh "$version" "$candidate_tag" "$digest" "$out"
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

    step "image and chart can be pulled without a login"
    private=
    anonymous_image "$image@$digest" || private="$private the image ($image);"
    anonymous_chart "$version" || private="$private the chart ($chart_image);"
    [ -z "$private" ] || fail "cannot be pulled without a login:$private a new package on ghcr.io may be private. An owner makes each of them public once (the package's settings on GitHub). This commit gets no candidate: the next push to main publishes"

    step "tag the digest $candidate_tag: the candidate exists"
    crane tag "$image@$digest" "$candidate_tag"
    tagged=$(remote_digest "$image:$candidate_tag")
    [ "$tagged" = "$digest" ] || fail "$image:$candidate_tag has the digest '$tagged', not $digest"

    summary "Published a candidate of \`$commit\`:"
    summary "- image \`$image:$candidate_tag@$digest\` ($platforms), each platform scanned"
    summary "- chart \`$charts/$chart_name\` version \`$version\`, which runs that digest and was installed on kind as that file"
else
    # --- release -----------------------------------------------------------------------------

    step "the candidate of the tagged commit"
    digest=$(remote_digest "$image:$candidate_tag")
    [ -n "$digest" ] || fail "there is no $image:$candidate_tag: the commit $commit has no candidate (its run on main failed, was re-run or published nothing). A release is a candidate that exists; tag a commit that has one"
    printf '%s is %s\n' "$candidate_tag" "$digest"
    # The tag is the last thing a candidate gets, and it is still only a tag. The chart of the
    # same commit is the second witness: it was pushed after the install on kind, and it names
    # the digest that was installed.
    dev=$(sh scripts/version.sh dev)
    helm template check "$charts/$chart_name" --version "$dev" --set pki.baseUrl=http://pki.example.invalid:8082 \
        --show-only templates/deployment.yaml > "$out/candidate-deployment.yaml" \
        || fail "the chart $dev, the candidate's, could not be fetched: without it the commit $commit has no candidate"
    runs=$(sed -n 's/^ *image: //p' "$out/candidate-deployment.yaml")
    [ "$runs" = "$image:$candidate_tag@$digest" ] \
        || fail "the candidate's chart $dev runs '$runs', and $image:$candidate_tag is $digest: the two are not one candidate"
    existing=$(remote_digest "$image:$tag")
    [ -z "$existing" ] || fail "$image:$tag exists already, with the digest $existing: a release is never written twice"
    existing=$(remote_digest "$chart_image:$version")
    [ -z "$existing" ] || fail "chart $version exists already: a release is never written twice"

    step "scan the candidate once more, each platform"
    # The findings known today, which may be more than on the day it was built.
    scan

    step "tag the same digest $tag"
    crane tag "$image@$digest" "$tag"
    tagged=$(remote_digest "$image:$tag")
    [ "$tagged" = "$digest" ] || fail "$image:$tag has the digest '$tagged', not the candidate's"
    anonymous_image "$image:$tag" || fail "$image:$tag cannot be pulled without a login"

    step "push the chart $version"
    # No tag is given: chart x.y.z runs image vx.y.z, as the chart has it.
    sh scripts/chart-package.sh "$version" '' "$digest" "$out"
    push_chart "$out/$chart_name-$version.tgz"
    anonymous_chart "$version" || fail "chart $version cannot be pulled without a login"

    step "draft the GitHub release"
    # shellcheck disable=SC2016 # the backticks are Markdown's, nothing is to expand
    {
        printf '## mobile-id-mock %s\n\n' "$version"
        printf '| | |\n|---|---|\n'
        printf '| Image | `%s:%s` |\n' "$image" "$tag"
        printf '| Digest | `%s` (%s), the bytes of `%s` |\n' "$digest" "$platforms" "$candidate_tag"
        printf '| Chart | `helm install mid %s/%s --version %s --set pki.baseUrl=…` |\n' "$charts" "$chart_name" "$version"
        printf '| Commit | %s |\n' "$commit"
        printf '| DEMO | compared with the fixtures of this commit: %s |\n\n' "$(cat src/main/resources/demo-version.txt)"
        printf 'Pin the digest: `%s@%s`.\n\n' "$image" "$digest"
        printf '### Changes\n\n<!-- What a relying party notices. -->\n\n'
        printf '### Chart\n\n<!-- Values keys that were added, renamed or removed (the keys are a contract). The first release says that it brings the chart. -->\n\n'
        printf '### Known gaps and differences\n\nSee the README at this tag.\n'
    } > "$out/release-notes.md"
    # A draft: the facts are filled in, the words are a person's, who then publishes it.
    GH_TOKEN=$token gh release create "$tag" --repo "${GITHUB_REPOSITORY:?}" --verify-tag --draft \
        --title "mobile-id-mock $version" --notes-file "$out/release-notes.md"

    summary "Released \`$tag\` of \`$commit\`:"
    summary "- image \`$image:$tag@$digest\`, the candidate \`$candidate_tag\`, not built again"
    summary "- chart \`$charts/$chart_name\` version \`$version\`"
    summary "- a draft GitHub release, for a person to complete and publish"
fi
