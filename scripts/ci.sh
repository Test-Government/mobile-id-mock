#!/bin/sh
# The gate: `devbox run ci`. One check per line; the first that fails ends the run.
# Nothing here needs Docker, a cluster or a credential, and nothing calls SK's DEMO.
set -eu
cd "$(dirname "$0")/.."

step() {
    printf '\n== %s\n' "$*"
    "$@"
}

step gitleaks git --redact --no-banner .
step shellcheck scripts/*.sh
# docker-compose.yml publishes ports on loopback only: every entry of a `ports:` list starts with
# 127.0.0.1, and there is at least one. A `ports:` written any other way fails as well.
# shellcheck disable=SC2016 # $0 is awk's
step awk '/^ *#/ { next } /^ *ports: *$/ { p = 1; next } p && /^ *- / { n++; if ($0 !~ /^ *- "127\.0\.0\.1:/) { bad = 1; print FNR ": " $0 }; next } { p = 0; if (/^ *ports:/) { bad = 1; print FNR ": " $0 } } END { exit bad || !n }' docker-compose.yml
step hadolint Dockerfile
# The image is scanned where it is built (devbox run e2e); the list of findings accepted there
# has a form and dates, and those can be checked here.
step sh scripts/image-scan.sh --check
# The verdict of the scheduled DEMO check and the gate that reads it before anything is
# published, against made-up verdicts: no network.
step sh scripts/drift-test.sh
# The versions a build is published under, and the switch that keeps publishing closed.
step sh scripts/publish-test.sh
step actionlint .github/workflows/*.yml
# What actionlint does not look for: actions that are not pinned by commit, tokens with more
# rights than a job needs, text of an event pasted into a script. Offline: it reads the files only.
step zizmor --offline .github/workflows
# renovate.json: every option exists and has a value it takes. It does not show what Renovate
# will do with the repository; only its first run does.
step renovate-config-validator --strict
# Automerge is on for every update (docs/pipeline.md, "A dependency update from pull request to
# release"). A rule that takes an update out of it says why, in its own description.
step jq --exit-status '.automerge == true and ([.packageRules[] | select(.automerge? == false and (has("description") | not))] == [])' renovate.json
# The devbox CLI the workflows install: the checksum beside the version is that version's. It
# downloads the release's archive once for a version (build/devbox-cli).
step sh scripts/devbox-cli.sh check
# The Helm chart: lint, render, validate, unit tests and its agreement with the mock, in a script
# of its own because it loops over Kubernetes versions and values files.
step sh scripts/chart.sh
step ./gradlew build
# The build rewrites docs/openapi.json from the annotations; the committed copy has to be that text.
step git diff --exit-code -- docs/openapi.json

printf '\n== ci: all checks passed\n'
