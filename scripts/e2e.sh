#!/bin/sh
# The cluster half of the gate: `devbox run e2e`. Needs a Docker daemon; kind, kubectl, helm,
# curl and jq come from devbox.json.
#
# It builds the image from the Dockerfile, scans it for known vulnerabilities
# (scripts/image-scan.sh), creates a kind cluster, runs ee-eid-test-pki in it
# (e2e/test-pki.yaml), installs the chart into a namespace that enforces the Pod Security
# "restricted" profile, and then asks the mock from outside the pod, through a node port.
#
#   E2E_OK_FLOW=1   also run the OK flows and the checks of the certificate (chain, OCSP,
#                   profile). The default is OK_FLOW in scripts/ok-flow.sh, which is 0, and it
#                   FAILS when switched on today: the pinned test PKI has no Mobile-ID issuer,
#                   so the mock answers 500 wherever a certificate is needed (README, "Known
#                   gaps"). The variable can switch the checks on for one run; it cannot switch
#                   them off once scripts/ok-flow.sh has them on, because publishing rests on
#                   them from then on.
#   E2E_IMAGE       an image that exists already, as the Docker daemon knows it (name:tag or
#                   name@sha256:…): it is installed in place of a build from the Dockerfile.
#                   scripts/publish.sh passes the image it has pushed.
#   E2E_KEEP=1      leave the cluster standing at the end, for a look around.
#   E2E_CLUSTER     name of the kind cluster (default mid-e2e); an existing one is replaced.
set -eu
cd "$(dirname "$0")/.."

. scripts/ok-flow.sh
E2E_OK_FLOW=${E2E_OK_FLOW:-$OK_FLOW}
[ "$OK_FLOW" != 1 ] || E2E_OK_FLOW=1
E2E_IMAGE=${E2E_IMAGE:-}
E2E_KEEP=${E2E_KEEP:-0}
cluster=${E2E_CLUSTER:-mid-e2e}

image=mobile-id-mock:e2e
chart=helm/mobile-id-mock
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
for tool in docker kind kubectl helm curl jq grype; do
    command -v "$tool" > /dev/null || fail "$tool is not on the PATH (docker is the machine's, the rest is devbox's)"
done
docker info > /dev/null || fail "no Docker daemon answers: this half of the gate cannot run here"

if [ -n "$E2E_IMAGE" ]; then
    step "take the image $E2E_IMAGE"
    docker image inspect "$E2E_IMAGE" > /dev/null || docker pull "$E2E_IMAGE"
    docker tag "$E2E_IMAGE" "$image"
else
    step "build the image from the Dockerfile"
    docker build --tag "$image" .
fi

step "scan the image for known vulnerabilities"
sh scripts/image-scan.sh "docker:$image"

step "create the kind cluster $cluster"
kind delete cluster --name "$cluster" > /dev/null 2>&1 || true
kind create cluster --name "$cluster" --config e2e/kind-cluster.yaml --wait 180s
kind load docker-image "$image" --name "$cluster"

step "the namespaces and the test PKI"
kubectl apply --filename e2e/namespaces.yaml
kubectl apply --filename e2e/test-pki.yaml
kubectl --namespace pki rollout status deployment/eid-test-pki --timeout 300s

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

step "helm install --wait into that namespace"
# A pod that breaks the profile is not created there, so the install would not become ready.
helm install "$release" "$chart" --namespace "$namespace" --values e2e/values.yaml --wait --timeout 180s
pod_is_sound "after the install"

step "helm test"
helm test "$release" --namespace "$namespace" --logs --timeout 120s

# --- from outside the pod ----------------------------------------------------------------

step "/health and /mid-api/version"
health
request GET "$mid/mid-api/version"
expect_status 200 "/mid-api/version"
[ "$(cat "$work/body")" = "$(cat src/main/resources/demo-version.txt)" ] \
    || fail "/mid-api/version is not src/main/resources/demo-version.txt: $(cat "$work/body")"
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

    # The profile: the comparison of a PKI leaf with DEMO's, which the build skips as PENDING.
    MID_PKI_BASE_URL=$pki_management MID_PKI_CA=$pki_ca \
        ./gradlew test --rerun --tests '*CertificateProfileSpec'
else
    step "OK flows: SWITCHED OFF (E2E_OK_FLOW=0)"
    printf 'Not run: the OK flows, the chain, OCSP and the profile of the certificate.\n'
    printf 'The pinned test PKI has no Mobile-ID issuer (README, "Known gaps").\n'
    # What the mock does instead is its defined failure, and that much is checked.
    request POST "$mid/mid-api/certificate" "$(certificate_body 01)"
    expect_status 500 "certificate of account 01 with a PKI that lacks the CA"
    expect_member .error 'Internal error' "certificate of account 01 with a PKI that lacks the CA"
    printf 'certificate of account 01: 500 Internal error, as long as the PKI lacks the CA\n'
fi

# --- upgrade and rollback ----------------------------------------------------------------

step "helm upgrade, then helm rollback"
# No chart was released before this one, so the rehearsal is this chart twice: revision 2
# changes one setting, revision 3 is revision 1 again. Each replaces the pod (Recreate), and
# with the pod go its sessions: the README's "One pod".
start_session signature 07
before=$session
helm upgrade "$release" "$chart" --namespace "$namespace" --values e2e/values.yaml \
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
while [ -n "$(kubectl --namespace pki get pods --selector app.kubernetes.io/name=eid-test-pki --output name)" ]; do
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
