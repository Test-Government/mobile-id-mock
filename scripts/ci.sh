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
step hadolint Dockerfile
step ./gradlew build
# The build rewrites docs/openapi.json from the annotations; the committed copy has to be that text.
step git diff --exit-code -- docs/openapi.json

printf '\n== ci: all checks passed\n'
