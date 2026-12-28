#!/bin/sh
# The cluster half of the gate: `devbox run e2e`. Needs a Docker daemon; kind, kubectl, helm,
# curl, jq and, for the OK flows, openssl come from devbox.json.
#
# It builds the image from the Dockerfile, scans it for known vulnerabilities
# (scripts/image-scan.sh), creates a kind cluster, installs ee-eid-test-pki in it from its
# published chart (pki_chart_version below, e2e/pki-values.yaml), installs the mock's chart into a namespace that enforces the Pod Security
# "restricted" profile, and then asks the mock from outside the pod, through a node port.
#
# The image it builds is for the machine's own platform and is loaded into the node under the
# name mobile-id-mock:e2e, which the install is told to run and never to pull. e2e/values.yaml
# says nothing about the image; what a run installs is printed ("the pod runs …").
#
#   E2E_OK_FLOW=1   also run the OK flows and the checks of the certificate (chain, OCSP,
#                   profile). The default is OK_FLOW in scripts/ok-flow.sh, which is 1: they
#                   run, and the variable cannot switch them off, because publishing rests on
#                   them. It matters only while that file says 0, when it switches them on for
#                   one run. They need the test PKI of pki_chart_version to have the Mobile-ID
#                   issuer the chart names (pki.ca): with an image that lacks it the mock
#                   answers 500 wherever a certificate is needed, and the run fails there.
#   E2E_CHART       a packaged chart (scripts/chart-package.sh) in place of helm/mobile-id-mock.
#                   Nothing is built, scanned or loaded then: the package is installed with its
#                   own default image, which is a digest in a registry, and the node pulls it.
#                   Gradle does not run then either, so with E2E_OK_FLOW=1 the profile of
#                   the certificate is not compared.
#                   scripts/publish.sh passes the package it is about to push, so that the
#                   chart that is published is the file that was installed, and the image the
#                   digest that ran.
#   E2E_PULL_SECRET_FILE
#                   with E2E_CHART: a Docker configuration file (auths) the node pulls that
#                   image with. scripts/publish.sh always passes one, so that the install does
#                   not depend on whether the package is public yet; that it is public is a
#                   check of its own there, made without a login.
#   E2E_KEEP=1      leave the cluster standing at the end, for a look around.
#   E2E_CLUSTER     name of the kind cluster (default mid-e2e); an existing one is replaced.
set -eu
cd "$(dirname "$0")/.."

. scripts/ok-flow.sh
E2E_OK_FLOW=${E2E_OK_FLOW:-$OK_FLOW}
[ "$OK_FLOW" != 1 ] || E2E_OK_FLOW=1
E2E_CHART=${E2E_CHART:-}
E2E_PULL_SECRET_FILE=${E2E_PULL_SECRET_FILE:-}
E2E_KEEP=${E2E_KEEP:-0}
cluster=${E2E_CLUSTER:-mid-e2e}

image=mobile-id-mock:e2e
if [ -n "$E2E_CHART" ]; then
    [ -f "$E2E_CHART" ] || { printf 'e2e: FAILED: E2E_CHART is no file: %s\n' "$E2E_CHART" >&2; exit 1; }
    [ -z "$E2E_PULL_SECRET_FILE" ] || [ -f "$E2E_PULL_SECRET_FILE" ] \
        || { printf 'e2e: FAILED: E2E_PULL_SECRET_FILE is no file: %s\n' "$E2E_PULL_SECRET_FILE" >&2; exit 1; }
    chart=$E2E_CHART
else
    [ -z "$E2E_PULL_SECRET_FILE" ] || { printf 'e2e: FAILED: E2E_PULL_SECRET_FILE is read only with E2E_CHART\n' >&2; exit 1; }
    chart=helm/mobile-id-mock
fi
# The test PKI: the chart of ee-eid-test-pki, which runs the image of the same commit by tag
# and digest. docker-compose.yml pins that image; `devbox run ci` fails when the two name
# different commits (scripts/chart.sh). A newer PKI is a new version here and the image of its
# commit there.
pki_chart=oci://ghcr.io/test-government/charts/ee-eid-test-pki
pki_chart_version=0.1.0-dev.20261202132519.g9d69af2
pull_secret=e2e-pull
release=mid
namespace=mid
deployment=mobile-id-mock
# Published on loopback by e2e/kind-cluster.yaml.
mid=http://127.0.0.1:18080
pki_ocsp=http://127.0.0.1:18081
pki_management=http://127.0.0.1:18082
pki_http=http://127.0.0.1:18083

work=$(mktemp -d)
# The cluster's credentials stay in a file of this run and out of the user's own kubeconfig.
KUBECONFIG=$work/kubeconfig
export KUBECONFIG

# What this run says about the image, as a values file beside e2e/values.yaml, which says
# nothing about it. Without E2E_CHART: the image built below and loaded into the node, never
# pulled, and with no digest to hold it to. With E2E_CHART: nothing, so that the package's own
# default runs (repository, tag and digest as they were packaged), and at most the name of the
# secret the node pulls it with.
image_values=$work/image-values.yaml
if [ -z "$E2E_CHART" ]; then
    printf 'image:\n  repository: %s\n  tag: %s\n  pullPolicy: Never\n' "${image%:*}" "${image#*:}" > "$image_values"
elif [ -n "$E2E_PULL_SECRET_FILE" ]; then
    printf 'image:\n  pullSecrets:\n    - name: %s\n' "$pull_secret" > "$image_values"
else
    printf '{}\n' > "$image_values"
fi

step() {
    printf '\n== e2e: %s\n' "$*"
}

fail() {
    printf 'e2e: FAILED: %s\n' "$*" >&2
    exit 1
}

# What a person needs to see when a step failed, then the teardown.
finish() {
    code=$?
    trap - EXIT
    if [ "$code" -ne 0 ] && [ -s "$KUBECONFIG" ]; then
        printf '\n== e2e: state of the cluster at the failure\n'
        kubectl get pods,services,events --all-namespaces || true
        kubectl --namespace "$namespace" describe pods || true
        kubectl --namespace "$namespace" logs --all-containers --prefix --tail 200 \
            --selector app.kubernetes.io/name=mobile-id-mock || true
        kubectl --namespace pki logs --tail 100 deployment/eid-test-pki || true
    fi
    if [ "$E2E_KEEP" = 1 ]; then
        printf '\ne2e: the cluster %s is left standing: kind delete cluster --name %s\n' "$cluster" "$cluster"
        printf 'e2e: its kubeconfig: %s\n' "$KUBECONFIG"
    else
        kind delete cluster --name "$cluster" > /dev/null 2>&1 || true
        rm -rf "$work"
    fi
    exit "$code"
}
trap finish EXIT

# --- asking the mock ---------------------------------------------------------------------

# request METHOD URL [BODY]: the status goes to $status, the body to $work/body.
request() {
    if [ $# -ge 3 ]; then
        status=$(curl --silent --show-error --max-time 60 --output "$work/body" --write-out '%{http_code}' \
            --request "$1" --header 'Content-Type: application/json' --data "$3" "$2") || status=000
    else
        status=$(curl --silent --show-error --max-time 60 --output "$work/body" --write-out '%{http_code}' \
            --request "$1" "$2") || status=000
    fi
}

expect_status() {
    [ "$status" = "$1" ] || fail "$2: HTTP $status, expected $1: $(cat "$work/body" 2> /dev/null || true)"
}

# expect_member JQ-PATH VALUE WHAT: a member of the JSON body.
expect_member() {
    actual=$(jq --raw-output "$1" "$work/body")
    [ "$actual" = "$2" ] || fail "$3: $1 is '$actual', expected '$2': $(cat "$work/body")"
}

# The mock's own accounts (README, "Accounts and outcomes"): Estonia, account NN.
phone() {
    printf '+372009000%s' "$1"
}

identity() {
    case $1 in
        01) printf 30001010015 ;;
        02) printf 30001010026 ;;
        03) printf 30001010037 ;;
        04) printf 30001010048 ;;
        05) printf 30001010059 ;;
        06) printf 30001010060 ;;
        07) printf 30001010070 ;;
        08) printf 30001010081 ;;
        09) printf 30001010092 ;;
        10) printf 30001010102 ;;
        11) printf 30001010113 ;;
        *) fail "no account $1" ;;
    esac
}

relying_party='"relyingPartyUUID":"00000000-0000-0000-0000-000000000000","relyingPartyName":"DEMO"'
# A SHA-256 value as the fixtures have it; the mock signs it and does not hash again.
hash='"hash":"93cSRnvwjUDaYV6W/mt+H4+l7cvIIRgNOnQRwWv0X8Q=","hashType":"SHA256","language":"ENG"'

certificate_body() {
    printf '{%s,"phoneNumber":"%s","nationalIdentityNumber":"%s"}' "$relying_party" "$(phone "$1")" "$(identity "$1")"
}

session_body() {
    printf '{%s,"phoneNumber":"%s","nationalIdentityNumber":"%s",%s}' "$relying_party" "$(phone "$1")" "$(identity "$1")" "$hash"
}

# start_session FLOW NN: creates a session of an account, its id goes to $session.
start_session() {
    request POST "$mid/mid-api/$1" "$(session_body "$2")"
    expect_status 200 "$1 of account $2"
    session=$(jq --raw-output '.sessionID' "$work/body")
    [ -n "$session" ] && [ "$session" != null ] || fail "$1 of account $2 answered no sessionID: $(cat "$work/body")"
}

# session_result FLOW NN RESULT: a session of an account completes with a result.
session_result() {
    start_session "$1" "$2"
    request GET "$mid/mid-api/$1/session/$session?timeoutMs=20000"
    expect_status 200 "status of the $1 of account $2"
    expect_member .state COMPLETE "status of the $1 of account $2"
    expect_member .result "$3" "status of the $1 of account $2"
    printf '%s of account %s: %s\n' "$1" "$2" "$3"
}

health() {
    request GET "$mid/health"
    expect_status 200 "/health"
    expect_member .status ok "/health"
}

# One pod, ready, never restarted, the process not root and the root file system read-only.
pod_is_sound() {
    pods=$(kubectl --namespace "$namespace" get pods --selector app.kubernetes.io/name=mobile-id-mock \
        --field-selector status.phase=Running --output json)
    [ "$(printf '%s' "$pods" | jq '.items | length')" = 1 ] || fail "$1: not exactly one running pod"
    [ "$(printf '%s' "$pods" | jq --raw-output '.items[0].status.containerStatuses[0].ready')" = true ] \
        || fail "$1: the pod is not ready"
    [ "$(printf '%s' "$pods" | jq '.items[0].status.containerStatuses[0].restartCount')" = 0 ] \
        || fail "$1: the container was restarted"
    [ "$(printf '%s' "$pods" | jq '.items[0].spec.containers[0].securityContext.readOnlyRootFilesystem')" = true ] \
        || fail "$1: the root file system is not read-only"
    uid=$(kubectl --namespace "$namespace" exec "deployment/$deployment" -- id -u)
    [ "$uid" = 65532 ] || fail "$1: the process runs as uid $uid, not 65532"
    printf 'one pod, ready, 0 restarts, uid %s, read-only root\n' "$uid"
}

# The lines the mock logged since a moment (date -u +%Y-%m-%dT%H:%M:%SZ).
mock_log_since() {
    kubectl --namespace "$namespace" logs "deployment/$deployment" --since-time "$1"
}

# --- the cluster -------------------------------------------------------------------------

step "preflight"
for tool in docker kind kubectl helm curl jq; do
    command -v "$tool" > /dev/null || fail "$tool is not on the PATH (docker is the machine's, the rest is devbox's)"
done
docker info > /dev/null || fail "no Docker daemon answers: this half of the gate cannot run here"

if [ -z "$E2E_CHART" ]; then
    command -v grype > /dev/null || fail "grype is not on the PATH (devbox has it)"
    step "build the image from the Dockerfile"
    docker build --tag "$image" .

    step "scan the image for known vulnerabilities"
    sh scripts/image-scan.sh "docker:$image"
fi

step "create the kind cluster $cluster"
kind delete cluster --name "$cluster" > /dev/null 2>&1 || true
kind create cluster --name "$cluster" --config e2e/kind-cluster.yaml --wait 180s
if [ -z "$E2E_CHART" ]; then
    # An image built here, for one platform, whole in the Docker daemon. A published image is
    # not loaded this way: it has several platforms, the daemon holds one of them, and
    # `kind load docker-image` of such a partly present image fails with Docker's containerd
    # image store. With E2E_CHART the node pulls the digest from the registry itself, as a
    # cluster does.
    kind load docker-image "$image" --name "$cluster"
fi

step "the namespaces and the test PKI"
kubectl apply --filename e2e/namespaces.yaml
helm install pki "$pki_chart" --version "$pki_chart_version" --namespace pki \
    --values e2e/pki-values.yaml --wait --timeout 300s
kubectl --namespace pki rollout status deployment/eid-test-pki --timeout 300s
printf 'the test PKI runs %s\n' "$(kubectl --namespace pki get deployment eid-test-pki \
    --output 'jsonpath={.spec.template.spec.containers[0].image}')"

step "the namespace refuses a pod that breaks the restricted profile"
# The control for what follows: the mock's pod and the helm test pod are created in this
# namespace, so each of them passed this admission. A namespace that enforced nothing would
# let everything through, and "the chart meets the profile" would be said of no check at all.
# Nothing is created: the API server is asked what it would do (--dry-run=server).
if kubectl --namespace "$namespace" run pod-security-control --image example.invalid/none:0 --restart Never \
    --privileged --dry-run=server > "$work/control.out" 2>&1; then
    cat "$work/control.out" >&2
    fail "the namespace $namespace admitted a privileged pod: it does not enforce the restricted profile"
fi
grep -q 'violates PodSecurity "restricted' "$work/control.out" \
    || { cat "$work/control.out" >&2; fail "the privileged pod was refused, but not by the restricted profile"; }
grep 'violates PodSecurity' "$work/control.out"

if [ -n "$E2E_PULL_SECRET_FILE" ]; then
    step "the pull secret for a package that is still private"
    kubectl --namespace "$namespace" create secret docker-registry "$pull_secret" \
        --from-file=.dockerconfigjson="$E2E_PULL_SECRET_FILE"
fi

step "helm install --wait into that namespace"
# A pod that breaks the profile is not created there, so the install would not become ready.
helm install "$release" "$chart" --namespace "$namespace" --values e2e/values.yaml --values "$image_values" \
    --wait --timeout 180s
installed=$(kubectl --namespace "$namespace" get deployment "$deployment" --output jsonpath='{.spec.template.spec.containers[0].image}')
printf 'the pod runs %s\n' "$installed"
if [ -n "$E2E_CHART" ]; then
    # The package's default and nothing this script put in its place: what the package renders
    # when nobody says anything about the image, which is how scripts/chart-package.sh checked
    # it when it made the package.
    helm template "$release" "$chart" --values e2e/values.yaml --show-only templates/deployment.yaml > "$work/default.yaml"
    expected=$(sed -n 's/^ *image: //p' "$work/default.yaml")
    [ "$installed" = "$expected" ] || fail "the pod runs '$installed', the package's default image is '$expected'"
    printf '%s\n' "$installed" | grep -Eq '@sha256:[a-f0-9]{64}$' || fail "the package's default image has no digest: $installed"
    # The node pulled it by that reference, and a reference with a digest is resolved by the
    # digest: these are the bytes the package names, whatever its tag points to and whether or
    # not that tag exists yet. What the node says it runs, for the log:
    kubectl --namespace "$namespace" get pods --selector app.kubernetes.io/name=mobile-id-mock \
        --output jsonpath='{.items[0].status.containerStatuses[0].imageID}{"\n"}'
fi
pod_is_sound "after the install"

step "helm test"
helm test "$release" --namespace "$namespace" --logs --timeout 120s

# --- from outside the pod ----------------------------------------------------------------

step "/health and /mid-api/version"
health
request GET "$mid/mid-api/version"
expect_status 200 "/mid-api/version"
# The form of DEMO's version line, with the numbers of this build (docs/adr/0015).
grep -Eqx 'Version: [0-9]{4}\.[0-9]{1,2}\.[0-9]+\. Built: [0-9]{2}\.[0-9]{2}\.[0-9]{4} [0-9]{2}:[0-9]{2}' "$work/body" \
    || fail "/mid-api/version has not the form of DEMO's version line: $(cat "$work/body")"
cat "$work/body"
printf '\n'

step "one flow per failure account"
request POST "$mid/mid-api/certificate" "$(certificate_body 05)"
expect_status 200 "certificate of account 05"
expect_member .result NOT_FOUND "certificate of account 05"
session_result signature 05 NOT_MID_CLIENT
session_result signature 06 DELIVERY_ERROR
session_result signature 07 USER_CANCELLED
session_result signature 08 SIGNATURE_HASH_MISMATCH
session_result signature 09 SIM_ERROR
session_result signature 10 PHONE_ABSENT
session_result signature 11 TIMEOUT
session_result authentication 07 USER_CANCELLED

step "request validation"
request POST "$mid/mid-api/certificate" '{}'
expect_status 400 "an empty certificate request"
expect_member .error 'relyingPartyName must not be null' "an empty certificate request"
request POST "$mid/mid-api/certificate" \
    "{$relying_party,\"phoneNumber\":\"37200900001\",\"nationalIdentityNumber\":\"$(identity 01)\"}"
expect_status 400 "a phone number without +"
expect_member .error 'phoneNumber must contain of + and numbers(8-30)' "a phone number without +"
request POST "$mid/mid-api/certificate" \
    "{\"relyingPartyUUID\":\"11111111-1111-1111-1111-111111111111\",\"relyingPartyName\":\"DEMO\",\"phoneNumber\":\"$(phone 01)\",\"nationalIdentityNumber\":\"$(identity 01)\"}"
expect_status 401 "another relying party"
expect_member .error 'Failed to authorize user' "another relying party"
request GET "$mid/mid-api/signature/session/00000000-0000-0000-0000-000000000000?timeoutMs=1000"
expect_status 404 "an unknown session"
expect_member .error 'Session does not exist' "an unknown session"
request GET "$mid/mid-api/certificate"
expect_status 405 "GET /mid-api/certificate"
printf '400, 400, 401, 404 and 405 as the fixtures have them\n'

if [ "$E2E_OK_FLOW" = 1 ]; then
    step "OK flows with certificates of the test PKI (E2E_OK_FLOW=1)"
    command -v openssl > /dev/null || fail "openssl is not on the PATH: the checks of the certificate need it"
    pki_ca=$(kubectl --namespace "$namespace" get deployment "$deployment" \
        --output jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="PKI_CA")].value}')

    request POST "$mid/mid-api/certificate" "$(certificate_body 01)"
    expect_status 200 "certificate of account 01"
    expect_member .result OK "certificate of account 01"
    jq --raw-output '.cert' "$work/body" | base64 --decode > "$work/leaf.der"
    openssl x509 -inform DER -in "$work/leaf.der" -out "$work/leaf.pem"

    for flow in signature authentication; do
        start_session "$flow" 01
        request GET "$mid/mid-api/$flow/session/$session?timeoutMs=20000"
        expect_status 200 "status of the $flow of account 01"
        expect_member .state COMPLETE "status of the $flow of account 01"
        expect_member .result OK "status of the $flow of account 01"
        [ "$(jq --raw-output '.signature.value | length > 0' "$work/body")" = true ] \
            || fail "the $flow of account 01 has no signature"
    done
    [ "$(jq --raw-output '.cert | length > 0' "$work/body")" = true ] \
        || fail "the authentication of account 01 has no certificate"

    # The chain: the leaf under the CA the mock was given, under a root the PKI publishes.
    curl --silent --show-error --fail --output "$work/issuer.der" "$pki_http/certs/$pki_ca.crt"
    openssl x509 -inform DER -in "$work/issuer.der" -out "$work/issuer.pem"
    curl --silent --show-error --fail --output "$work/roots.pem" "$pki_http/trust/community-roots.pem"
    curl --silent --show-error --fail --output "$work/cas.pem" "$pki_http/trust/community-cas.pem"
    openssl verify -CAfile "$work/roots.pem" -untrusted "$work/issuer.pem" "$work/leaf.pem"

    # OCSP: the address is the one in the certificate, which resolves inside the cluster only,
    # so its host is replaced by the port published on loopback and its path kept.
    ocsp_uri=$(openssl x509 -in "$work/leaf.pem" -noout -ocsp_uri)
    case $ocsp_uri in
        http://eid-test-pki.pki.svc:8081*) ;;
        *) fail "the certificate's OCSP address is '$ocsp_uri', not the PKI's PKI_OCSP_BASE" ;;
    esac
    openssl ocsp -issuer "$work/issuer.pem" -cert "$work/leaf.pem" -CAfile "$work/cas.pem" \
        -url "$pki_ocsp${ocsp_uri#http://eid-test-pki.pki.svc:8081}" > "$work/ocsp.txt" 2>&1 \
        || { cat "$work/ocsp.txt" >&2; fail "the OCSP request"; }
    cat "$work/ocsp.txt"
    grep -q 'leaf.pem: good' "$work/ocsp.txt" || fail "OCSP does not answer good for the mock's certificate"
    grep -q 'Response verify OK' "$work/ocsp.txt" || fail "the OCSP answer does not verify"

    # The profile: the comparison of a PKI leaf with DEMO's, which the build skips because it
    # has no PKI to ask (CertificateProfileSpec runs it when MID_PKI_BASE_URL is set).
    #
    # NO GRADLE WITH E2E_CHART. scripts/publish.sh calls this script with E2E_CHART while it
    # holds the token that writes the published packages and a Docker login made with it, and
    # Gradle runs the wrapper's jar, every plugin and every test dependency as programs of that
    # process. Nothing is lost by it: the comparison asks the PKI for a leaf and reads the
    # fixtures, so it says nothing about the chart or the image, and the `e2e` job of the same
    # run (publish.yml: read-only token, no E2E_CHART, `release` needs it) has made it for
    # this commit. scripts/publish-test.sh fails when a Gradle call here is not inside
    # `if [ -z "$E2E_CHART" ]; then`.
    if [ -z "$E2E_CHART" ]; then
        MID_PKI_BASE_URL=$pki_management MID_PKI_CA=$pki_ca \
            ./gradlew test --rerun --tests '*CertificateProfileSpec'
    else
        printf 'Not run with E2E_CHART: the profile of the certificate. No Gradle runs beside the publishing token.\n'
    fi
else
    step "OK flows: SWITCHED OFF (E2E_OK_FLOW=0)"
    printf 'Not run: the OK flows, the chain, OCSP and the profile of the certificate.\n'
    printf 'scripts/ok-flow.sh has them off, and with them publishing.\n'
fi

# --- upgrade and rollback ----------------------------------------------------------------

step "helm upgrade, then helm rollback"
# No chart was released before this one, so the rehearsal is this chart twice: revision 2
# changes one setting, revision 3 is revision 1 again. Each replaces the pod (Recreate), and
# with the pod go its sessions: the README's "One pod".
start_session signature 07
before=$session
helm upgrade "$release" "$chart" --namespace "$namespace" --values e2e/values.yaml --values "$image_values" \
    --set config.COMPLETION_DELAY_MS=0 --wait --timeout 180s
[ "$(helm status "$release" --namespace "$namespace" --output json | jq '.version')" = 2 ] || fail "the upgrade is not revision 2"
pod_is_sound "after the upgrade"
health
request GET "$mid/mid-api/signature/session/$before?timeoutMs=1000"
expect_status 404 "a session from before the upgrade"
session_result signature 07 USER_CANCELLED
delay=$(kubectl --namespace "$namespace" get deployment "$deployment" \
    --output jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="COMPLETION_DELAY_MS")].value}')
[ "$delay" = 0 ] || fail "after the upgrade COMPLETION_DELAY_MS is '$delay', not 0"

helm rollback "$release" 1 --namespace "$namespace" --wait --timeout 180s
[ "$(helm status "$release" --namespace "$namespace" --output json | jq '.version')" = 3 ] || fail "the rollback is not revision 3"
pod_is_sound "after the rollback"
health
session_result signature 07 USER_CANCELLED
delay=$(kubectl --namespace "$namespace" get deployment "$deployment" \
    --output jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="COMPLETION_DELAY_MS")].value}')
[ "$delay" = 1000 ] || fail "after the rollback COMPLETION_DELAY_MS is '$delay', not 1000"

# --- the PKI away --------------------------------------------------------------------------

step "the test PKI stopped: the mock answers 500 with its fixed body and stays live"
kubectl --namespace pki scale deployment/eid-test-pki --replicas 0
attempts=0
while [ -n "$(kubectl --namespace pki get pods --selector app.kubernetes.io/name=ee-eid-test-pki --output name)" ]; do
    attempts=$((attempts + 1))
    [ "$attempts" -le 60 ] || fail "the PKI's pod is still there after two minutes"
    sleep 2
done
since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
# Account 02: the mock has not asked the PKI for it before, so nothing it kept can answer.
request POST "$mid/mid-api/certificate" "$(certificate_body 02)"
expect_status 500 "certificate of account 02 without the PKI"
expect_member .error 'Internal error' "certificate of account 02 without the PKI"
[ "$(jq --raw-output 'keys_unsorted | join(",")' "$work/body")" = error,time,traceId ] \
    || fail "the 500 is not the error body: $(cat "$work/body")"
mock_log_since "$since" > "$work/mock.log"
grep -E 'ee-eid-test-pki (is unreachable at|at .* did not answer)' "$work/mock.log" \
    || { cat "$work/mock.log" >&2; fail "the mock's log does not say that the PKI is away"; }
health
session_result signature 07 USER_CANCELLED
pod_is_sound "without the PKI"

step "/metrics has counted what this pod was asked, the failed request to the PKI included"
# Before the restart below: the counts are the pod's own and start again with it.
request GET "$mid/metrics"
expect_status 200 "/metrics"
for series in \
    'http_server_requests_seconds_count\{method="POST",status="500",uri="/mid-api/certificate"\} [1-9]' \
    'http_server_requests_seconds_bucket\{method="GET",status="200",uri="/mid-api/signature/session/\{sessionId\}",le="\+Inf"\} [1-9]' \
    'mock_pki_requests_seconds_count\{operation="fetch",outcome="(error|timeout)"\} [1-9]' \
    'mock_sessions_live [1-9]' \
    'mock_sessions_evicted_total 0' \
    'mock_status_polls_open 0' \
    'process_cpu_seconds_total [0-9]' \
    'process_resident_memory_bytes [1-9]' \
    'jvm_memory_used_bytes\{'; do
    grep -Eq "^$series" "$work/body" || { cat "$work/body" >&2; fail "/metrics has no sample $series"; }
    printf 'found: %s\n' "$series"
done
if grep -F 'uri="/metrics"' "$work/body"; then
    fail "the scrape is counted as a request of the mock"
fi

step "the test PKI back, the mock restarted after it"
kubectl --namespace pki scale deployment/eid-test-pki --replicas 1
kubectl --namespace pki rollout status deployment/eid-test-pki --timeout 300s
kubectl --namespace "$namespace" rollout restart "deployment/$deployment"
kubectl --namespace "$namespace" rollout status "deployment/$deployment" --timeout 180s
pod_is_sound "after the restart"
health
session_result signature 07 USER_CANCELLED

printf '\n== e2e: all checks passed'
if [ "$E2E_OK_FLOW" != 1 ]; then
    printf ' (the OK flows and the checks of the certificate are switched off)'
fi
printf '\n'
