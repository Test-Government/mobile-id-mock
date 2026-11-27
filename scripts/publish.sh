#!/bin/sh
# Publishing, the last step of the pipeline (.github/workflows/publish.yml, docs/pipeline.md).
# Never run by hand and never from a session: it needs the workflow's token and refuses any
# event but the first attempt of a push.
#
#   sh scripts/publish.sh candidate   on a push to main, after `ci` and `e2e` passed for the commit:
#                                     build the image once, push it as sha-<short>, install that
#                                     digest on kind, push the chart x.y.z-dev.… that runs it
#   sh scripts/publish.sh release     on an owner's tag vx.y.z: give the candidate of the tagged
#                                     commit the tag vx.y.z WITHOUT building again, push the
#                                     chart x.y.z, draft the GitHub release
#
# Before anything is pushed, in this order:
#   1. the switch (scripts/ok-flow.sh). Closed: `candidate` says so and ends well, having
#      published nothing; `release` fails, because a tag asked for a release there cannot be;
#   2. the event: a push, first attempt, of main or of a tag v*, and for a tag: on main, and
#      equal to the version (scripts/version.sh);
#   3. the DEMO gate (scripts/drift-gate.sh).
#
# What is NOT here: no signature, no SBOM, no provenance attestation; no `latest` and no
# floating tag. An image tag or a chart version that exists is never written again.
#
# Needs GH_TOKEN (the job's token: packages: write, actions: read, issues: read; for a release
# also contents: write), GITHUB_ACTOR, GITHUB_REPOSITORY and Docker with buildx.
set -eu
cd "$(dirname "$0")/.."

image=ghcr.io/test-government/mobile-id-mock
charts=oci://ghcr.io/test-government/charts
chart_name=mobile-id-mock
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
    closed="publishing is CLOSED (OK_FLOW=0 in scripts/ok-flow.sh): the e2e run cannot show an OK flow with certificates of the test PKI, so nothing is published. README, \"Publishing is closed\"."
    if [ "$mode" = release ]; then
        fail "$closed A tag cannot release while it is."
    fi
    summary "Nothing was published: $closed"
    exit 0
fi

# --- 2. the event ----------------------------------------------------------------------------

step "the event"
[ "${GITHUB_ACTIONS:-}" = true ] || fail "this runs in the publishing workflow only"
[ "${GITHUB_EVENT_NAME:-}" = push ] || fail "the event is '${GITHUB_EVENT_NAME:-}': only a push publishes"
[ "${GITHUB_RUN_ATTEMPT:-}" = 1 ] || fail "this is attempt ${GITHUB_RUN_ATTEMPT:-?} of the run: a re-run publishes nothing. Push a new commit, or tag the next version"
[ -n "${GH_TOKEN:-}" ] || fail "GH_TOKEN is not set"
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

# --- 3. the DEMO gate ------------------------------------------------------------------------

step "the DEMO gate"
sh scripts/drift-gate.sh

# --- the registry ----------------------------------------------------------------------------

step "log in to ghcr.io"
# In the runner's own Docker and Helm configuration, which ends with the job. An empty
# configuration beside it is what the checks "without a login" use.
anonymous=$(mktemp -d)
trap 'rm -rf "$anonymous"' EXIT
printf '%s' "$GH_TOKEN" | docker login ghcr.io --username "${GITHUB_ACTOR:?}" --password-stdin
printf '%s' "$GH_TOKEN" | helm registry login ghcr.io --username "$GITHUB_ACTOR" --password-stdin

# The digest a tag of the image has in the registry; empty when there is no such tag.
remote_digest() {
    crane digest "$image:$1" 2> /dev/null || true
}

# Whoever rolls this out pulls without a login: a package that came out private is a failure.
anonymous_image() {
    DOCKER_CONFIG=$anonymous crane digest "$1" > /dev/null \
        || fail "$1 cannot be pulled without a login: the package is private. An owner makes it public once (the package's settings on GitHub); the next push publishes"
}

anonymous_chart() {
    HELM_REGISTRY_CONFIG=$anonymous/helm-registry.json DOCKER_CONFIG=$anonymous \
        helm show chart "$charts/$chart_name" --version "$1" > /dev/null \
        || fail "chart $1 cannot be pulled without a login: the package charts/$chart_name is private. An owner makes it public once"
}

chart_exists() {
    helm show chart "$charts/$chart_name" --version "$1" > /dev/null 2>&1
}

push_chart() {
    chart_exists "$version" && fail "chart $version exists already: a version is never written twice"
    # TAG is empty for a release: chart x.y.z runs image vx.y.z, as the chart has it.
    sh scripts/chart-package.sh "$version" "$1" "$digest" "$out"
    helm push "$out/$chart_name-$version.tgz" "$charts"
    anonymous_chart "$version"
}

mkdir -p "$out"

if [ "$mode" = candidate ]; then
    # --- candidate ---------------------------------------------------------------------------

    [ -z "$(remote_digest "$candidate_tag")" ] || fail "$image:$candidate_tag exists already: a tag is never written twice"

    step "build the image for linux/amd64 and scan it"
    created=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    docker buildx create --name publish --driver docker-container > /dev/null
    # One set of arguments for both builds: the second takes every layer from the first's cache.
    # The runtime stage runs nothing, so linux/arm64 needs no emulation: it is the same jar on
    # the arm64 base image.
    set -- --builder publish --provenance=false --sbom=false \
        --label "org.opencontainers.image.title=mobile-id-mock" \
        --label "org.opencontainers.image.description=Mock of SK's Mobile-ID REST API for tests" \
        --label "org.opencontainers.image.source=$source_url" \
        --label "org.opencontainers.image.url=$source_url" \
        --label "org.opencontainers.image.revision=$commit" \
        --label "org.opencontainers.image.version=$version" \
        --label "org.opencontainers.image.created=$created" \
        --label "org.opencontainers.image.licenses=MIT" \
        .
    docker buildx build --platform linux/amd64 --load --tag mobile-id-mock:candidate "$@"
    sh scripts/image-scan.sh docker:mobile-id-mock:candidate

    step "push $image:$candidate_tag for linux/amd64 and linux/arm64"
    docker buildx build --platform linux/amd64,linux/arm64 --push --tag "$image:$candidate_tag" \
        --metadata-file "$out/image.json" "$@"
    digest=$(jq --raw-output '."containerimage.digest" // ""' "$out/image.json")
    printf '%s\n' "$digest" | grep -Eqx 'sha256:[a-f0-9]{64}' || fail "the build reported no digest: $(cat "$out/image.json")"
    [ "$(remote_digest "$candidate_tag")" = "$digest" ] || fail "the registry has another digest under $candidate_tag than the build reported"
    anonymous_image "$image@$digest"

    step "install the pushed digest on kind (scripts/e2e.sh)"
    docker pull "$image@$digest"
    E2E_IMAGE="$image@$digest" sh scripts/e2e.sh

    step "push the chart $version"
    push_chart "$candidate_tag"

    summary "Published a candidate of \`$commit\`:"
    summary "- image \`$image:$candidate_tag@$digest\` (linux/amd64, linux/arm64)"
    summary "- chart \`$charts/$chart_name\` version \`$version\`, which runs that digest"
else
    # --- release -----------------------------------------------------------------------------

    step "the candidate of the tagged commit"
    digest=$(remote_digest "$candidate_tag")
    [ -n "$digest" ] || fail "there is no $image:$candidate_tag: the commit $commit has no candidate (its run on main failed, was re-run or published nothing). A release is a candidate that exists; tag a commit that has one"
    existing=$(remote_digest "$tag")
    if [ -n "$existing" ]; then
        fail "$image:$tag exists already, with the digest $existing: a release is never written twice"
    fi
    chart_exists "$version" && fail "chart $version exists already: a release is never written twice"
    printf '%s is %s\n' "$candidate_tag" "$digest"

    step "scan the candidate once more"
    # The findings known today, which may be more than on the day it was built.
    sh scripts/image-scan.sh "registry:$image@$digest"

    step "tag the same digest $tag"
    crane tag "$image@$digest" "$tag"
    [ "$(remote_digest "$tag")" = "$digest" ] || fail "$image:$tag does not have the candidate's digest"
    anonymous_image "$image:$tag"

    step "push the chart $version"
    push_chart ''

    step "draft the GitHub release"
    # shellcheck disable=SC2016 # the backticks are Markdown's, nothing is to expand
    {
        printf '## mobile-id-mock %s\n\n' "$version"
        printf '| | |\n|---|---|\n'
        printf '| Image | `%s:%s` |\n' "$image" "$tag"
        printf '| Digest | `%s` (linux/amd64, linux/arm64), the bytes of `%s` |\n' "$digest" "$candidate_tag"
        printf '| Chart | `helm install mid %s/%s --version %s --set pki.baseUrl=…` |\n' "$charts" "$chart_name" "$version"
        printf '| Commit | %s |\n' "$commit"
        printf '| DEMO | compared with the fixtures of this commit: %s |\n\n' "$(cat src/main/resources/demo-version.txt)"
        printf 'Pin the digest: `%s@%s`.\n\n' "$image" "$digest"
        printf '### Changes\n\n<!-- What a relying party notices. -->\n\n'
        printf '### Chart\n\n<!-- Values keys that were added, renamed or removed (the keys are a contract). The first release says that it brings the chart. -->\n\n'
        printf '### Known gaps and differences\n\nSee the README at this tag.\n'
    } > "$out/release-notes.md"
    # A draft: the facts are filled in, the words are a person's, who then publishes it.
    gh release create "$tag" --repo "${GITHUB_REPOSITORY:?}" --verify-tag --draft \
        --title "mobile-id-mock $version" --notes-file "$out/release-notes.md"

    summary "Released \`$tag\` of \`$commit\`:"
    summary "- image \`$image:$tag@$digest\`, the candidate \`$candidate_tag\`, not built again"
    summary "- chart \`$charts/$chart_name\` version \`$version\`"
    summary "- a draft GitHub release, for a person to complete and publish"
fi
