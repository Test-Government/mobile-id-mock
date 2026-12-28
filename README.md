# mobile-id-mock

Local/CI mock of SK's [Mobile-ID (MID) REST API](https://github.com/SK-EID/MID), standing in for the
DEMO service (`https://tsp.demo.sk.ee/mid-api`). Covers the certificate request, signing and
authentication with their status polls, and the version. Its answers are DEMO's answers; its users are
its own, and a test run or a file read at start-up can add more ([Adding accounts](#adding-accounts)). Modelled on [smart-id-mock](https://github.com/Test-Government/smart-id-mock) (same stack, same
package layout).

For test environments only, never for production. A community project: not a product of SK ID
Solutions and not endorsed by it or affiliated with it. Mobile-ID is SK ID Solutions' trademark.

SK publishes no machine-readable specification for this API. The contract is three things together:
the API document in `SK-EID/MID`, SK's `mid-rest-java-client`, and what DEMO answers. The build checks
the mock against the last two: SK's client drives it, and its answers are compared with answers DEMO
gave ([Compared with DEMO](#compared-with-demo)). Nothing checks it against the API document; where the
mock follows the document and not a fixture, or neither, [Known differences](#known-differences) says so.

## Stack

Java 25 · Javalin · Jackson (reads request bodies, writes nothing) · Gradle. Sessions are
held in memory, in a map of the mock's own. Metrics: Micrometer, in the Prometheus text format.
Tests: Spock + rest-assured. Signing uses the JDK's own providers.

Certificates aren't embedded: the mock fetches each user's leaves and keys at runtime from
[ee-eid-test-pki](https://github.com/Test-Government/ee-eid-test-pki) (`PKI_BASE_URL`, issuing CA
`PKI_CA`), so a client's OCSP/CRL validation resolves against that PKI. **An `OK` flow needs a PKI
that has the Mobile-ID issuer `PKI_CA` names**; without one it needs a `CertificateProvider` of the
caller's own, as the tests have. See [Run with the test PKI](#run-with-the-test-pki). An added
account can name another CA of that PKI ([Adding accounts](#adding-accounts)).

How the mock uses the PKI (`pki/EidTestPkiCertificateProvider`):

- A leaf is the PKI's. The mock downloads its PKCS#12 and, only if the PKI answers 404, has the identity
  issued: once, both leaves in one call, then downloads again. The PKI issues a leaf anew on every
  issue call, so the mock never issues what the PKI already has.
- One identity (country and identity number) is handled by one request at a time, so concurrent first
  uses issue it once.
- The mock keeps a leaf for as long as it runs and does not ask again. ee-eid-test-pki keeps issued
  leaves in its container and loses them when the container is recreated: **restart the mock after the
  PKI**, or the mock serves certificates the PKI does not know.
- Every call has a timeout (`PKI_TIMEOUT_MS`, for connecting and for each answer). A PKI that is
  unreachable, slow, without the CA or answering anything unexpected ends the request with HTTP 500
  and one log line that says which.

## Run

```bash
devbox run ci                # the gate: the checks of scripts/ci.sh, ./gradlew build and the chart's among them
devbox run e2e               # the cluster half (scripts/e2e.sh): needs Docker, see "On Kubernetes"
                             # what runs when, and what is published: docs/pipeline.md
./gradlew build              # compile + test, and build/libs/mobile-id-mock-<version>-all.jar
./gradlew run                # serve on :8080
curl localhost:8080/health   # {"status":"ok"}
java -jar build/libs/mobile-id-mock-*-all.jar
```

The build needs a JDK 25. [Devbox](https://www.jetify.com/devbox) provides it and the gate's other
tools from `devbox.json` (`devbox run ci`, or `devbox shell` and then the `./gradlew` lines above);
with a JDK 25 of your own, `./gradlew` works without Devbox.

### A first request

A relying party starts a session and polls its status. With the mock on `:8080`, a signature for
account 07, whose sessions end as `USER_CANCELLED` ([Accounts and outcomes](#accounts-and-outcomes)):

```bash
curl -s -X POST localhost:8080/mid-api/signature -H 'Content-Type: application/json' -d '{
  "relyingPartyUUID": "00000000-0000-0000-0000-000000000000", "relyingPartyName": "DEMO",
  "phoneNumber": "+37200900007", "nationalIdentityNumber": "30001010070",
  "hash": "LPJNul+wow4m6DsqxbninhsWHlwfp0JecwQzYpOLmCQ=", "hashType": "SHA256", "language": "ENG" }'
# {"sessionID":"<id>"}
curl -s 'localhost:8080/mid-api/signature/session/<id>?timeoutMs=10000'
# {"state":"COMPLETE","result":"USER_CANCELLED","time":"…","traceId":"…"}
```

`hash` is the Base64 of the digest to sign, here the SHA-256 of `hello`. The poll waits until the
session completes, `COMPLETION_DELAY_MS` after it was created. For an authentication the paths
are `/mid-api/authentication` and `/mid-api/authentication/session/<id>`, with the same body.

Account 01 (`+37200900001`, `30001010015`) ends as `OK`, and its poll answers
`{"state":"COMPLETE","result":"OK","signature":{"algorithm":"…","value":"…"},"time":"…","traceId":"…"}`.
An `OK` session needs a certificate: without a test PKI that issues Mobile-ID certificates
behind `PKI_BASE_URL`, the first request of that account is answered 500 with
`{"error":"Internal error",…}` ([Run with the test PKI](#run-with-the-test-pki)). The failure
accounts 05 to 11 need no PKI.

### Container image

`Dockerfile` builds the image in two stages: the jar on a JDK 25, then a JRE 25 that holds the jar
and nothing else of the build. The base images are pinned by tag and digest.

```bash
docker build -t mobile-id-mock:local .
docker run --rm -p 8080:8080 --read-only --tmpfs /tmp mobile-id-mock:local
```

**The second line has not run from this repository.** The gate lints the `Dockerfile`
(hadolint) and builds no image from it; `devbox run e2e` builds one and runs it in a pod of the
chart ([On Kubernetes](#on-kubernetes)), where it is seen to start as user 65532 with a read-only
root file system. The rest of what is said below is what the file asks for, not what an image
was seen to do.

- The process is the JVM, as user 65532 (not root), listening on 8080 (`PORT`). No shell takes part.
- The root file system may be read-only. The mock writes no file; the JVM needs a writable `/tmp`.
- The heap follows the container's memory limit: the image sets
  `JAVA_TOOL_OPTIONS=-XX:MaxRAMPercentage=75.0`, three quarters of the limit. Set the variable to
  change that. Without a limit the JVM sizes itself by the memory of the machine.
- The JVM is started with `-XX:+ExitOnOutOfMemoryError`: a mock that runs out of heap ends and
  leaves the restart to whatever runs the container. The flag is on the command line, so setting
  `JAVA_TOOL_OPTIONS` does not drop it.
- The JVM is process 1 and receives the stop signal itself: see [Stopping](#stopping).
- The image has no `HEALTHCHECK`. `GET /health` answers `{"status":"ok"}` as soon as the mock
  listens, whether or not the PKI is there: point a probe at it.
- A build from the `Dockerfile` carries no labels; the publishing workflow adds them
  (`org.opencontainers.image.*`: title, description, source, url, revision, version, created,
  licenses). What is published and under which name: [Pipeline and releases](#pipeline-and-releases).

## Run with the test PKI

```bash
docker compose up --build
```

**This has not run from this repository either**: nothing has started the compose file. What
follows describes what it is written to do.

[`docker-compose.yml`](docker-compose.yml) starts the mock next to
[ee-eid-test-pki](https://github.com/Test-Government/ee-eid-test-pki), pinned by tag and digest.

**An `OK` flow needs a PKI image that has the Mobile-ID issuer**, the CA that `PKI_CA` names
(`community-eidq2021e`). With an image that lacks it, whatever answers with a certificate or a
signature is HTTP 500: the certificate request of every account but 05 and the sessions of the
accounts 01 to 04. Request validation, the sessions of the accounts 05 to 11 and the wiring
described here work without that CA.

Every port the compose file publishes is bound to the host's loopback address (`127.0.0.1`): the
mock's 8080 and the PKI's 8180, 8181 and 8082. The PKI's management API issues certificates and
hands out their private keys to whoever reaches it, so it is not for the network. `devbox run ci`
refuses a published port without that prefix.

### Three kinds of address

They are set on three different parties, and mixing them up is the usual mistake.

| | Address | Who is configured with it | Who calls it |
| --- | --- | --- | --- |
| 1 | The mock's own: `http://mobile-id-mock:8080/mid-api` inside the compose network, `http://localhost:8080/mid-api` from the host | the relying party | the relying party |
| 2 | The PKI's management API, port 8082: `PKI_BASE_URL` | the mock | the mock, nobody else |
| 3 | The addresses inside each certificate: the issuer's certificate and CRL (`PKI_HTTP_BASE`, port 8080) and the OCSP responder (`PKI_OCSP_BASE`, port 8081) | **the PKI** | whoever validates the certificate: the relying party |

- The mock never calls the addresses of kind 3 and has no setting for them. It also needs no
  setting for its own address: no answer of the Mobile-ID API contains one.
- The PKI writes the addresses of kind 3 into a certificate when it issues it, and they have to
  resolve **where the certificate is validated**. A certificate has one set of them, so one PKI
  serves relying parties in one place:
  - **in the compose network** (the default): `http://eid-test-pki:8080` and
    `http://eid-test-pki:8081`, the PKI's service name;
  - **on the host** (a test run, an IDE): the service name does not resolve there. Start with
    `PKI_HTTP_BASE=http://localhost:8180 PKI_OCSP_BASE=http://localhost:8181 docker compose up --build`:
    the compose file passes both to the PKI and publishes its two ports under those numbers, on
    loopback. A container cannot validate such a certificate, because `localhost` is the container
    itself.
- A change of these two settings reaches certificates issued afterwards. Recreate the PKI
  container and restart the mock to have every certificate with the same addresses.
- The PKI's CA certificates are part of its image and carry the addresses they were made with,
  whatever the two settings say. Give the relying party the issuing CA and its root as trusted
  (the PKI serves them on port 8080, under `/certs/` and `/trust/`), so that it never follows an
  address inside a CA certificate.

### Order

1. The PKI. `depends_on` holds the mock back until the PKI's health check passes.
2. The mock. **Restart it whenever the PKI container was recreated** (`docker compose restart
   mobile-id-mock`): the PKI loses its issued certificates with its container, and a mock that kept
   running serves certificates the PKI's OCSP responder and CRL know nothing about.
3. The relying party, once it can fetch what it trusts from the PKI.

The mock itself starts without the PKI and answers `/health` without it; it asks the PKI when the
first request needs a certificate.

## On Kubernetes

[`helm/mobile-id-mock`](helm/mobile-id-mock/README.md) is a Helm chart for the mock: one pod, a
Service, the configuration above as values. Its README has the values, what the chart needs (a
test PKI, whose address is the one required value) and what it cannot do: the mock keeps its
sessions in memory, so it runs as one pod and a rollout ends every open session. Two values,
both off by default, have a Prometheus scrape the mock's [metrics](#metrics):
`metrics.serviceMonitor.enabled` for the Prometheus Operator and `metrics.podAnnotations.enabled`
for a Prometheus that reads `prometheus.io/` annotations.

```bash
helm install mid ./helm/mobile-id-mock --set pki.baseUrl=http://<pki service>.<namespace>.svc:8082
```

`devbox run ci` lints, renders and unit-tests the chart without a cluster. `devbox run e2e`
([`scripts/e2e.sh`](scripts/e2e.sh)) is the half that needs one: it builds the image, scans it
for known vulnerabilities ([`scripts/image-scan.sh`](scripts/image-scan.sh): a High or Critical
finding with a published fix fails; what was accepted, until when and why is in
[`e2e/grype.yaml`](e2e/grype.yaml)), creates a
[kind](https://kind.sigs.k8s.io/) cluster, runs the test PKI beside the chart ([`e2e/`](e2e)),
installs the chart into a namespace that enforces the Pod Security "restricted" profile, runs
`helm test`, and then asks the mock through a node port: health and version, one session per
failure account, request validation, the `OK` flows, an upgrade and a rollback, the PKI
stopped, and the metrics of that. It needs a Docker daemon; the `e2e` workflow runs it on every pull request.

The `OK` flows are a certificate, a signature and an authentication of account 01, and the
checks of the certificate behind them: its chain under the PKI's CA and root, the answer of the
OCSP responder it names, and the profile of a PKI leaf against DEMO's (`CertificateProfileSpec`).
They are switched by `OK_FLOW` in [`scripts/ok-flow.sh`](scripts/ok-flow.sh), which is 1, and
they need the test PKI the script installs (`pki_chart_version`) to have the Mobile-ID issuer:
with an image that lacks it the run fails at the first of them.

## Pipeline and releases

[`docs/pipeline.md`](docs/pipeline.md) tells the whole of it: what each check proves, the weekly
comparison with DEMO and the gate it puts before publishing, what a green run on `main`
entitles somebody to roll out, how a dependency update travels from Renovate's pull request to
a release, what stays manual, and what has not happened even once.
[`docs/releasing.md`](docs/releasing.md) has the versions and what is published under which
name.

In short: **a merge to `main` is a release.** Every push to `main` that passes `ci`, `e2e` and
the DEMO gate is published under the next version `x.y.z`, one above the highest that exists:
image
`ghcr.io/test-government/mobile-id-mock:vx.y.z`, to be pinned with its digest, and chart
`x.y.z` at `oci://ghcr.io/test-government/charts/mobile-id-mock`, which runs that image by
digest. The digest is scanned and installed on kind from that chart before it gets its tag,
and that tag is what makes the version a release. Nothing of a release is in git: there is no
git tag and no GitHub release, and the image (label) and the chart (annotation) name their
commit as `org.opencontainers.image.revision`;
[`docs/releasing.md`](docs/releasing.md#from-a-version-to-its-commit) has the commands. The
files keep `x.y.z-SNAPSHOT`; a person raises the minor or the major version by a pull request.
A gap in the numbers is a run that failed, and its chart can be in the registry without being
a release: name the version of a release. There is no `latest`. Nothing is signed.

### What stands before a release

**No release has been made.** The registry holds builds of `main` named by their commit (image
`sha-<commit>`, chart `0.1.0-dev.…`) and no version. The rule of this mock is that nothing is
published unless API, signing and certificates are shown to match SK's DEMO, and a push to
`main` is held to all three before it publishes. What a push to `main` needs to become a
release:

1. The switch, `OK_FLOW` in [`scripts/ok-flow.sh`](scripts/ok-flow.sh), is 1. With it
   `scripts/e2e.sh` runs the `OK` flows for signing and authentication on every pull request
   and every push, with the certificate under the PKI's CA and root, OCSP `good`, and the
   profile of a PKI leaf equal to DEMO's (`CertificateProfileSpec`, run and not skipped), and
   nothing outside that file can leave them out. At 0 the script leaves them out and a push to
   `main` ends green having published nothing: the setting for a time without a test PKI that
   issues Mobile-ID certificates.
2. `docker-compose.yml` (the image, by tag and digest) and `scripts/e2e.sh` (the chart,
   `pki_chart_version`) have to pin a build of
   [ee-eid-test-pki](https://github.com/Test-Government/ee-eid-test-pki) that has a Mobile-ID
   issuer, the CA that `PKI_CA` names, and a Mobile-ID leaf profile. With a build that lacks
   them the `e2e` check fails at the first `OK` flow, on the pull request and on `main`.
3. The scheduled DEMO check has a `match` for the fixtures of the commit, reached by the probe
   of the commit, that is at most 8 days old, and no `sk-drift` issue is open. The check has
   run once, started by hand, and left a `match`.
4. `ci / ci` and `e2e / ci` are required checks of `main`: set in the organisation's tofu
   (`Test-Government/.github`) once each has reported, not by a click. They are not required
   today.
5. Both packages on ghcr.io are public. While one is private a push fails with a message that
   names it: for the image before a chart is pushed, for the chart before any tag.

## API

Under `/mid-api`, as on DEMO:

| Method and path | Answer |
| --- | --- |
| `POST /certificate` | `{result, cert, time, traceId}`: `OK` with the signing certificate, or `NOT_FOUND` without `cert` |
| `POST /signature`, `POST /authentication` | `{sessionID}` |
| `GET /signature/session/{id}?timeoutMs=`, `GET /authentication/session/{id}?timeoutMs=` | `{state, result, signature{algorithm, value}, cert, time, traceId}`; `result` once complete, `signature` for `OK`, `cert` for an `OK` authentication |
| `GET /version` | a version line in the form of DEMO's, `Version: <year>.<week>.<n>. Built: <dd.MM.yyyy HH:mm>`, with the mock's own values ([Known differences](#known-differences)) |
| any error | `{error, time, traceId}` with 400, 401, 404, 405, 413 or 500 |
| `HEAD` of a path that has `GET` | the answer to `GET` without the body |

Outside `/mid-api` the mock has routes of its own: `/health`, [`/metrics`](#metrics) and
[`/admin/accounts`](#adding-accounts).

The generated OpenAPI document is served at `/openapi.json` with Swagger UI at `/docs`; the committed
copy [`docs/openapi.json`](docs/openapi.json) is rewritten on every build. It describes the mock; it is
not SK's.

A session is decided when it is created and completes `COMPLETION_DELAY_MS` later. A status poll
sleeps until that moment or until `timeoutMs` (1000 to 120000, default 10000), whichever is first:
no polling inside, an answer at the moment of completion, one parked virtual thread per waiting poll.

### Stopping

On `SIGTERM` or `SIGINT` (`docker stop`, a pod that is replaced, Ctrl-C) the mock
(`http/GracefulStop`):

1. stops listening, so a new connection is refused, while open connections stay. A request that
   arrives on one of them from then on is answered `503` with `{"error":"Service unavailable",…}`
   and `Connection: close`, and reaches no route: a mock that is going away starts no session;
2. waits for the open requests, at most `STOP_TIMEOUT_MS`: a status poll is answered when its
   session completes or its `timeoutMs` runs out, as always;
3. when that time is up, answers every poll that still waits with `RUNNING`, the answer of a
   poll whose `timeoutMs` ran out, gives those answers 2 seconds to be written, and ends.

Whoever stops the mock has to leave it `STOP_TIMEOUT_MS` and a few seconds: `docker stop
--time 30`, and in the chart `terminationGracePeriodSeconds`, which refuses less. The sessions
are gone with the process either way. With no request open the mock ends at once.

### Metrics

`GET /metrics`, on the port that serves everything else, answers the mock's own numbers in the
Prometheus text format (`metrics/MockMetrics`). It is always on, needs no setting and asks for
no credential, like the rest of the mock. The names and labels are the ones the other
Test-Government mocks use where they measure the same thing, so one dashboard reads all of them.

| Metric | Labels | What it says |
| --- | --- | --- |
| `http_server_requests_seconds` (histogram) | `method`, `uri`, `status` | Every answered request and how long it took. `uri` is the route (`/mid-api/signature/session/{sessionId}`), never a concrete path, and `NOT_FOUND` for a request that matched no route (a 404 or 405 of the server). A status poll is counted with the time it was held open, so its latency is the wait, not the mock's work |
| `mock_sessions_live` (gauge) | | Sessions the mock holds: created and not yet past `SESSION_TTL_MINUTES`, complete or not. At most 10,000 |
| `mock_sessions_evicted_total` (counter) | | Sessions removed before their retention was over because the store was at its bound ([Sessions in memory](#sessions-in-memory)). Anything above 0 means status polls were answered 404 for sessions the mock had created |
| `mock_status_polls_open` (gauge) | | Status polls waiting for their session to complete or their `timeoutMs` to pass |
| `mock_pki_requests_seconds` (histogram) | `operation`, `outcome` | The mock's requests to ee-eid-test-pki: `operation` is `fetch` (the PKCS#12 of a leaf) or `issue`; `outcome` is `success` (an answer the mock goes on with, the 404 of a leaf that is not issued yet included), `timeout` (`PKI_TIMEOUT_MS`) or `error` (any other answer, or no connection). A leaf is asked for once per identity and kept, so these stop growing once every account of a run has been used |
| `process_cpu_seconds_total`, `process_resident_memory_bytes` | | CPU time and resident memory of the process |
| `jvm_memory_used_bytes`, `jvm_gc_pause_seconds`, `jvm_threads_live_threads`, … | Micrometer's | Micrometer's JVM, process and system meters under their usual names: heap and non-heap by pool, garbage collection, threads, classes, file descriptors, uptime, CPU usage |

Both histograms have the buckets 5, 10, 25, 50, 100, 250, 500 ms, 1, 2.5, 5, 10, 30 and 60 s.

A scrape is not traffic of the mock: it is not in `http_server_requests_seconds` and not in the
access log. `/health` is in both. During the [stop](#stopping) a scrape is answered 503 like
any other request. The resident memory is read from `/proc` and has no value where there is
none. The chart can tell a Prometheus to scrape the mock: [On Kubernetes](#on-kubernetes).

The signature is made over the submitted hash itself, never hashed again: ECDSA with the value as
`r || s` (64 bytes for P-256) for an EC key, PKCS#1 v1.5 over the DigestInfo for an RSA key.

### Accounts and outcomes

The mock has its own users (`outcome/TestAccounts`); none of them is a test number of DEMO. An account
is the pair of phone number and national identity number, and its outcome is the one of this table
until somebody replaces it ([Adding accounts](#adding-accounts)) or unless the file the mock starts
with says otherwise ([Accounts from a file](#accounts-from-a-file)). Account `NN` exists once per country:

| `NN` | Estonia: phone / identity number | Lithuania: phone / identity number | Session result |
| --- | --- | --- | --- |
| 01 | `+37200900001` / `30001010015` | `+37000900001` / `30001015011` | `OK` |
| 02 | `+37200900002` / `30001010026` | `+37000900002` / `30001015022` | `OK` |
| 03 | `+37200900003` / `30001010037` | `+37000900003` / `30001015033` | `OK` |
| 04 | `+37200900004` / `30001010048` | `+37000900004` / `30001015044` | `OK` |
| 05 | `+37200900005` / `30001010059` | `+37000900005` / `30001015055` | `NOT_MID_CLIENT` |
| 06 | `+37200900006` / `30001010060` | `+37000900006` / `30001015066` | `DELIVERY_ERROR` |
| 07 | `+37200900007` / `30001010070` | `+37000900007` / `30001015077` | `USER_CANCELLED` |
| 08 | `+37200900008` / `30001010081` | `+37000900008` / `30001015088` | `SIGNATURE_HASH_MISMATCH` |
| 09 | `+37200900009` / `30001010092` | `+37000900009` / `30001015099` | `SIM_ERROR` |
| 10 | `+37200900010` / `30001010102` | `+37000900010` / `30001015109` | `PHONE_ABSENT` |
| 11 | `+37200900011` / `30001010113` | `+37000900011` / `30001015112` | `TIMEOUT` |

The rule behind the table: phone `+372009000NN` or `+370009000NN`; identity number `30001010NN` or
`30001015NN` followed by its check digit.

- The phone numbers have a national number that starts with 0. As far as the published numbering plans
  of Estonia and Lithuania say, no subscriber has such a number, so none of them is somebody's phone.
- The identity numbers are personal codes in a valid form with a correct check digit (both countries
  compute it the same way): a man born on 1 January 1900.
- Every certificate of these accounts is issued to `TESTER ÕIE` (given name) `MOCK-ŽŠ TESTING` (surname). The country of a
  certificate follows the phone number: `LT` for `+370`, `EE` otherwise.

The certificate request answers `OK` with the signing certificate for every account but 05, and
`NOT_FOUND` for 05 and for any pair that is not in the table. A session of a pair that is not in the
table ends as `NOT_MID_CLIENT`. The request is validated first, as DEMO validates it: an identity
number is 11 digits, a phone number `+` and 8 to 30 digits; the check digit is not checked.

### Adding accounts

More accounts can be added while the mock runs (`http/AdminRoutes`,
[ADR 0012](docs/adr/0012-accounts-added-at-run-time.md)). An account is named in the path by its
pair, the identity number first:

| Method and path | Answer |
| --- | --- |
| `GET /admin/accounts` | `{accounts}`: every account, the 22 built-in ones as they are now and then the added ones in the order of adding |
| `GET /admin/accounts/{nationalIdentityNumber}/{phoneNumber}` | that account, built-in or added: `{label, nationalIdentityNumber, phoneNumber, endResult, givenName, surname, builtIn}`, and `ca` before `builtIn` when the account names a CA |
| `PUT /admin/accounts/{nationalIdentityNumber}/{phoneNumber}` | adds the account, or replaces the account that has the pair, built-in or added, and answers it. Body: `{endResult, givenName, surname, ca}` |
| `DELETE /admin/accounts/{nationalIdentityNumber}/{phoneNumber}` | removes the added account and answers it; sets a built-in account back to what it was built as and answers that |
| `POST /admin/accounts/reset` | goes back to the accounts the mock started with and answers that list: removes every added account, sets every built-in one back and, when the mock started with a file, sets the file's accounts again |

```sh
curl -X PUT localhost:8080/admin/accounts/30001010124/+37200900012   -H 'Content-Type: application/json' -d '{"endResult":"USER_CANCELLED"}'
# {"label":"A1 EE","nationalIdentityNumber":"30001010124","phoneNumber":"+37200900012","endResult":"USER_CANCELLED","givenName":"TESTER ÕIE","surname":"MOCK-ŽŠ TESTING","builtIn":false}
```

- **`endResult`** is one of the session results of the table above and has to be there.
  `givenName` and `surname` are the name the account's certificates are issued under; one that
  is absent or blank is the name the built-in accounts were built with.
- **`ca`** is the PKI's name of the CA that issues the account's certificates, the signing and
  the authentication one, in place of the CA the mock is configured with (`PKI_CA`). It is
  optional. An account without one is answered without the member, and a `PUT` without it
  replaces an account that had one by an account that has none.
  ```sh
  curl -X PUT localhost:8080/admin/accounts/30001010124/+37200900012   -H 'Content-Type: application/json' -d '{"endResult":"OK","ca":"<the PKI's name of the CA>"}'
  ```
  - **The name is letters, digits, `.`, `_` and `-`**, kept without the white space around it,
    and not `.` or `..`. Any other is 400 with `ca must be the name of a CA: letters, digits, '.', '_' and '-'`.
  - **The mock does not ask whether the PKI has that CA.** With one it lacks, whatever needs the
    account's certificate is HTTP 500, and the log says `has no issuing CA <name>`: the
    certificate request, and a session that ends as `OK`. An account with another result needs
    no certificate for its session.
  - **A built-in account has no `ca`**: a `PUT` that gives one any is 400 with
    `The CA of a built-in account cannot be changed`. The built-in accounts are the mock's as
    configured.
  - **The same identity number under two CAs is two leaves**, one in each. Replacing an account
    with another `ca` makes the mock ask that CA from then on; the leaf under the first stays
    in the PKI.
  - **Whoever validates the certificate needs that CA's chain**: the PKI serves every CA it
    has, and a relying party trusts the ones it is given.
- **An added account does what a built-in one with its result does**: the certificate request
  answers `OK` unless the result is `NOT_MID_CLIENT`, a session ends with the result, and the
  country of the certificate follows the phone number. A session that exists is not changed by
  adding, replacing or removing an account.
- **A built-in account can be given another result and cannot be removed.** After a `PUT` it
  keeps its label, its place in the list, its name and its CA, and `builtIn` stays `true`. `DELETE`
  sets it back to what it was built as, and so does `reset` unless the mock started with a file
  that gives it another result. The table above is true of a mock without such a file that was
  just started or reset; `GET /admin/accounts` says what a running one does.
- **The name of a built-in account cannot be changed**: a `PUT` that gives one another name is
  400 with `The name of a built-in account cannot be changed`. A certificate issued under
  another name would stay in the PKI, and no reset of the mock would take it back.
- **A name is kept without the white space around it.** One with a control character is 400
  with `givenName must not contain control characters` (or `surname`). Nothing else about a
  name is checked: what the PKI takes for one has not been tried.
- **The pair has the form the API accepts**, with the API's message and 400 for any other: 11
  digits, `+` and 8 to 30 digits. The `+` may be written as it is or as `%2B`. An account that
  does not exist is 404 with `Account does not exist`.
- **Nobody is asked for a credential**, and the routes are always there. Whoever can reach the
  mock can list, add, replace and remove accounts, the built-in ones and the ones another test
  run added included, and nothing bounds their number.
- **Added accounts and the result a built-in one was given are in the memory of the process**
  and are gone when it ends. `PUT` answers
  the same however often it is sent, so a test run adds its accounts at its start. Accounts a
  mock should have after every start go into a file: [Accounts from a file](#accounts-from-a-file).
- **The name is used when the PKI issues the certificate, and not after.** The mock asks the
  PKI for the leaf of an identity number first and has one issued only when there is none, and
  it keeps a leaf for as long as it runs. An identity number the PKI already has a leaf for
  keeps that leaf and its name, and replacing an account with another name does not change a
  certificate the mock has served.
- **Whose number an added pair is, is up to whoever adds it.** The mock's own accounts are
  nobody's; use pairs made by their rule (a number above 11) unless a test needs others.

### Accounts from a file

`ACCOUNTS_FILE` names a JSON file of accounts the mock sets before it listens
([ADR 0013](docs/adr/0013-accounts-from-a-file-at-start.md)), so that a restart does not lose
them. Without the variable there is no file and nothing here applies.

```json
{"accounts": [
  {"nationalIdentityNumber": "30001010124", "phoneNumber": "+37200900012", "endResult": "USER_CANCELLED"},
  {"nationalIdentityNumber": "30001015131", "phoneNumber": "+37000900013", "endResult": "OK", "givenName": "MARI", "surname": "TAMM", "ca": "<the PKI's name of a CA>"}
]}
```

```sh
ACCOUNTS_FILE=accounts.json java -jar build/libs/mobile-id-mock-*-all.jar
docker run --rm -p 8080:8080 -v "$PWD/accounts.json:/accounts.json:ro" -e ACCOUNTS_FILE=/accounts.json mobile-id-mock:local
```

- **The file has the shape of the list.** What `GET /admin/accounts` answers is such a file, so
  the accounts of a running mock can be saved and given to the next one. Members the mock does
  not read, `label` and `builtIn` among them, are ignored. The text is UTF-8, with or without
  a byte order mark, and has nothing after the object.
- **An entry is a `PUT` of that account** and is held to the same: the form of the pair, an
  `endResult` of the mock's, names without control characters and kept without the white space
  around them, and a `ca` of the form a CA's name has, or none. An entry for a built-in pair
  gives that account the entry's result, has the built-in name or none and has no `ca`.
- **The accounts of the file are added accounts**, with `builtIn` false and the labels `A1`,
  `A2` and so on in the order of the file, the same at every start. The list has them after the
  built-in accounts and before those added over the routes, whose labels go on counting.
- **They can be replaced and removed over the routes like any added account**, until the next
  reset or restart. **`reset` goes back to what the mock started with**: the built-in accounts
  and the file's, each as the file has it. A test run that resets when it is done leaves a
  shared mock with the accounts its deployment gave it.
- **A file the mock cannot use stops it.** It ends with exit code 1 and one line,
  `Not started: ACCOUNTS_FILE <path>: <reason>`, when the value is no path or names a
  directory, the file is not there or cannot be read, is not JSON of this shape, has text after
  the object, has an entry a `PUT` would refuse, or names one pair twice. White space around
  the value is not part of the path. The
  reason names the entry by its position (`entry 3: endResult must not be null`) and has no
  number and no name of it. No account of a refused file is set.
- **The file is read once.** A changed file is the mock's after its next start.
- **In the log**: one line with the number of accounts read and the path, then every account
  of the file by its label, as after a `PUT`.
- **The numbers are whoever's wrote the file**, as with a `PUT`. No file of accounts is part of
  this repository or of the image. On Kubernetes the file is a ConfigMap or a Secret of the
  deployment, mounted with the chart's `extraVolumes`
  ([chart README](helm/mobile-id-mock/README.md#accounts-from-a-file)).

### What is on the wire

Every JSON answer is written member by member in `http/Answers`: which members there are, in which
order, and when a member is absent. No member is ever `null`, the text has no whitespace, strings
escape `"`, `\` and control characters only, and the bytes are UTF-8. No serialisation library takes
part: the application's JSON mapper (`http/RequestJson`) reads request bodies and cannot write.
`WireFormatSpec` holds the bytes of every answer.

The headers of an answer are `Date`, `Content-Type` and `Content-Length`, and with a 400
`Connection: close`: the mock closes the connection after a 400, as DEMO does. A 405 has no `Allow`
header, as on DEMO. `Content-Type` is `application/json` for JSON and `text/plain;charset=UTF-8` for
the version. Nothing is compressed, whatever the caller accepts.

No answer is the web framework's own: a path that is no route, a method a route does not have, a body
that cannot be read and a failure inside the mock are all written in `http/Answers` as the error body.
`WireFormatSpec` holds the bytes and the header names of each.

A request body is a JSON object whose known members are strings. Nothing is converted: a number or a
boolean where a string belongs is a 400, like an array, `null`, no body or text that is not JSON.
Unknown members are ignored, and a member that is `null` is read as absent.

The log names an account by its label (`account 07 EE`, `account A1 EE` for an added one) or says
`a pair that is not an account`; it has no phone or identity number of a request that matched a
route. A request that matched none is logged with its path, so a mistyped path under
`/admin/accounts`, and a method an account's path does not have (`POST` to it, answered 405),
puts its pair in the log.

## Configuration

| Env var               | Default                                | Purpose                                  |
| --------------------- | -------------------------------------- | ---------------------------------------- |
| `PORT`                | `8080`                                 | HTTP port                                |
| `PKI_BASE_URL`        | `http://eid-test-pki:8082`             | ee-eid-test-pki management API           |
| `PKI_CA`              | `community-eidq2021e`                  | Issuing CA of the leaves in that PKI, for every account that names none |
| `PKI_TIMEOUT_MS`      | `10000`                                | Timeout of every call to that PKI: for connecting, and for each answer |
| `RP_UUID`             | `00000000-0000-0000-0000-000000000000` | DEMO relying party UUID (case-sensitive) |
| `RP_NAME`             | `DEMO`                                 | DEMO relying party name (any case)       |
| `COMPLETION_DELAY_MS` | `1000`                                 | Delay before a session completes         |
| `SESSION_TTL_MINUTES` | `5`                                    | Minutes a session is kept in memory after it was created; lower it for a load test ([Sessions in memory](#sessions-in-memory)) |
| `STOP_TIMEOUT_MS`     | `20000`                                | Time open requests get to finish when the mock is stopped |
| `ACCOUNTS_FILE`       | `""`                                   | Path of a JSON file of accounts the mock starts with; empty for none ([Accounts from a file](#accounts-from-a-file)) |

A variable that is not set, or is blank, is read from the Java system property of the same name
(`java -DPORT=9090 -jar …`); the default applies when there is no such property either.

The addresses inside a certificate (issuer certificate, CRL, OCSP) are not the mock's to
configure: they are set on the PKI. See [Three kinds of address](#three-kinds-of-address).

### Sessions in memory

A session is kept for `SESSION_TTL_MINUTES` from the moment it was created, whether or not it
was polled, and the mock holds at most 10,000 sessions at a time. That number is fixed
(`InMemorySessionStore.MAX_SESSIONS`): it keeps whoever can reach the mock from filling its
memory with sessions.

- **Which sessions go first.** A session created while 10,000 are held takes the place of the
  oldest one, the one created longest ago. The newest session is never the one removed.
- **What a client sees.** A status poll for a removed session is answered 404
  `Session does not exist`, the same answer as for an expired session or an id that never
  existed.
- **The log line.** Sessions removed for the bound, not for their age, are reported in a `WARN`
  line that begins with their number: `… session(s) removed before their retention was over,
  the oldest first`. There is at most one such line in 10 seconds, so a burst makes one line and
  not thousands. Expiry is not logged. The same removals are the counter
  `mock_sessions_evicted_total` ([Metrics](#metrics)), and `mock_sessions_live` says how full
  the store is.
- **Load tests.** The bound is reached by a client that creates sessions faster than
  10,000 ÷ retention: 33 a second for the default of 5 minutes, 166 a second for 1 minute. From
  then on the mock keeps the newest 10,000 sessions, so a session lives for 10,000 ÷ the rate of
  creation: 10 seconds at 1,000 sessions a second. A load test that creates sessions faster than
  that should lower `SESSION_TTL_MINUTES`, to `1` if its client has read every result within a
  minute, and look for the line above in the log.

## Compared with DEMO

`./gradlew build` runs these comparisons, none of which leaves the machine:

- **SK's client** (`ClientAcceptanceSpec`): `mid-rest-java-client` 1.7 drives the certificate, signing
  and authentication flows, parses every answer with its own classes, maps the accounts' outcomes
  to its own exceptions, and its `MidAuthenticationResponseValidator` accepts the authentication.
- **DEMO's answers** (`demo/DemoFixtureSpec`): the request sequences of `demo/DemoCase` are replayed
  against the mock, with the mock's own accounts, and the answers must be the ones in the fixtures
  (all cases but the one that only measures the long poll).

Not a comparison with DEMO: the certificates of the tests are built from the certificate profiles in
the fixtures (`pki/TestCerts`), and `demo/CertificateProfileSpec` reads the profile of such a
certificate back and expects the same profile. That is a round trip. It proves that the reader and the
builder of profiles agree on everything a profile holds, so the replay above runs with certificates of
DEMO's shape, and it proves nothing about the certificates the mock serves outside the tests. That
comparison is the last case of the same spec, a leaf of the test PKI against DEMO's profile: it
needs a PKI to ask, so `./gradlew build` skips it and `devbox run e2e` runs it
([Known gaps](#known-gaps)).

### Fixtures: answers, not users

`src/test/resources/demo` has one file per case. A fixture holds what DEMO answered and nothing about
whom it answered:

- The requests are written with placeholders (`{phoneNumber}`, `{nationalIdentityNumber}`). Which of
  SK's test numbers provokes a case on DEMO, and which of the mock's accounts stands for it in the
  replay, is in `demo/Persona`: the only place in the repository that has SK's test numbers.
- In an answer, every value that belongs to the user or to the moment is a placeholder
  (`demo/Template`): `{phoneNumber}`, `{nationalIdentityNumber}` (and the two malformed forms a request
  can carry them in, `{phoneNumberWithoutPlus}` and `{nationalIdentityNumberTenDigits}`), `{sessionID}`,
  `{time}`, `{traceId}`, `{certificate}`, `{signature}`. A placeholder replaces one value of one known
  form (a UUID, 32 hexadecimal digits, Base64 of a certificate) in the text of the answer and touches
  nothing around it. A time, trace id or session id that does not have the form stays and shows up as a
  difference; a `cert` or signature value that cannot be read never stays, it becomes
  `{notACertificate}` or `{notASignature}`, a difference as well.
- A certificate is kept as its profile (`demo/CertificateProfile`) under `facts`: issuer and subject by
  attribute type, order and string type, with the subject's values as placeholders (`{givenName}`,
  `{surname}`, `{country}`, `{nationalIdentityNumber}`); the kind of key; the signature algorithm; the
  length of validity; the extensions in their order with their criticality and, where the value says
  nothing about the person, their value. The serial number and the key identifiers are kept as their
  length; the certificate, the key and the names are not kept.
- A signature is kept as its length and the scheme under which it verified against the certificate.
- A body is the text of the bytes DEMO sent, with the placeholders in it.
- Of the headers every name is kept. The value is kept for those that describe the answer
  (`Template.HEADERS_KEPT`); it is `{httpDate}` for `Date`, `{cookie}` for `Set-Cookie` and `{value}`
  for any other, so nothing of a session or a token can reach a file.
- `elapsedMs` is the time from sending a request to having its answer, of the last poll when a status
  was polled more than once (`polls`).

```json
{
    "case" : "certificate-not-mid-client",
    "form" : "raw",
    "harvested" : "2026-11-27",
    "demoVersion" : "Version: 2026.46.1. Built: 17.11.2026 12:30",
    "exchanges" : [ {
        "request" : { "method" : "POST", "path" : "/certificate", "body" : {
            "relyingPartyUUID" : "00000000-0000-0000-0000-000000000000", "relyingPartyName" : "DEMO",
            "phoneNumber" : "{phoneNumber}", "nationalIdentityNumber" : "{nationalIdentityNumber}" } },
        "response" : {
            "status" : 200,
            "headers" : { "content-length" : [ "96" ], "content-type" : [ "application/json" ], "date" : [ "{httpDate}" ] },
            "body" : "{\"result\":\"NOT_FOUND\",\"time\":\"{time}\",\"traceId\":\"{traceId}\"}" },
        "elapsedMs" : 37,
        "polls" : 1
    } ]
}
```

All 49 fixtures are from one harvest. The comparison (`demo/Comparison`) is the same for the mock and
for DEMO: the status; the body byte for byte, so members, order, absence, whitespace and escaping; and
of the headers `Content-Type`, `Connection` and `Allow`, each of which has to be there with the same
value or not be there. The other headers are not compared: `Date` differs by the second, and
`Content-Length` follows from the body, whose certificates and signatures differ in length. DEMO sent
no header beyond these.

The mock's certificates come from another CA than DEMO's, so the replay compares a certificate's
profile without what belongs to the issuing CA: the values of the issuer's name and the addresses in
the authority information access and the CRL distribution points.

### The harvest and the check

The fixtures are only as current as their last comparison with DEMO. That is one task, the only one
that calls the real service, with SK's test numbers:

```bash
./gradlew demoSync                   # core cases: fail if DEMO's answers differ from the fixtures
./gradlew demoSync -Pscope=full      # every case
./gradlew demoSync -Pmode=harvest    # every case, and rewrite the fixtures and demo-version.txt
./gradlew demoSync -Pcase=<name>     # one case (with either mode)
```

The harvest keeps the raw body and the headers of every answer, reduces them to placeholders and
facts, and writes that: no test number, certificate or signature of DEMO reaches a file. Before it
writes anything it checks every reduced answer for what a fixture must not hold (`demo/Hygiene`: SK's
test numbers in any form, a run of Base64 as long as a certificate or a signature, a PEM block, a name
from a certificate), and if one of them holds any of it, it writes no file at all and fails. The check
makes the same reduction and the same comparison as the build, with DEMO in the mock's place and the
whole certificate profile, the issuer included.

A workflow runs the check once a week (`.github/workflows/demo-drift.yml`,
`scripts/demo-drift.sh`): the core cases, once, without a retry. It keeps the outcome as a
verdict, `match`, `drift`, `no-verdict` or `broken`, with the time, the commit, DEMO's version
line and the git trees of the fixtures and of the probe's own code. A `drift` opens the issue
labelled `sk-drift` with the report, or adds to the open one (`scripts/drift-issue.sh`). The run
stays green for `match`, `drift` and `no-verdict`: a DEMO that changed, or did not answer, is
not a defect of `main`. It is red, with the verdict `broken`, when the probe itself did not work.
`scripts/drift-gate.sh` is what reads the verdicts before anything is published: it passes only
when the newest verdict is a `match`, at most 8 days old, for the fixtures and the probe of the
commit at hand, and no `sk-drift` issue is open. Only a run that says `no-verdict` is passed
over; a run that failed, or left nothing to read, closes the gate.

The `test` task leaves `DemoSyncSpec` out by name, so no build runs it, whatever the environment
says, and on a CI machine the probe refuses unless the scheduled workflow's script started it
(`demo/DemoGuard`).

It sends one request at a time, half a second apart, and refuses to send more than the worst case of
the selected cases (core: at most 20 requests, in practice 14; full: at most 103, in practice 72).
DEMO is a shared service: run it on a schedule, never per build, never in parallel. A DEMO that does
not answer, or answers 5xx, aborts the run without a verdict, and so does a first request (the
version line) that is answered with 403, 429, a redirect or an HTML page: that is something in
front of DEMO. Later in a run such an answer is compared like any other and shows as drift. The
report is `build/reports/demo-sync.txt`. Beside it, `demo-sync.json` says the same for a
program: its `outcome` is `match`, `drift`, `no-verdict`, or `broken` when the probe threw (and
`harvested` or `refused` for a harvest). The task's exit code cannot tell them apart: a run
without a verdict ends like one that matched.

## Working on the mock

- [`AGENTS.md`](AGENTS.md): the rules a change has to keep, for people and agents alike.
- [`docs/adr/`](docs/adr/README.md): the decisions behind the design, one file each.
- [`docs/pipeline.md`](docs/pipeline.md) and [`docs/releasing.md`](docs/releasing.md): the
  checks, publishing, dependency updates, versions.
- [`refs/`](refs/README.md): how to get SK's documentation next to the code for reading
  (`./gradlew fetchRefs`), and why none of it is committed.

## Known gaps

- **Certificates.** An `OK` flow needs an ee-eid-test-pki that has the Mobile-ID issuer `PKI_CA`
  names; with a PKI that lacks it, it works only with a `CertificateProvider` of the caller's own.
  The comparison of a PKI leaf with DEMO's profile (`CertificateProfileSpec`) needs a PKI as well:
  it runs with `MID_PKI_BASE_URL` set, which `devbox run e2e` does, and `./gradlew build` skips it.
  The fixtures hold the profiles of eight DEMO certificates, for signing and authentication, of
  three chains; a PKI leaf is compared with two of them, the signing and the authentication
  certificate of one chain.
- **A CA an account names has not been tried with a PKI.** The build has the provider ask a
  stand-in for the PKI's management API under two CAs, and `scripts/e2e.sh` runs its `OK` flows
  with account 01, under `PKI_CA`. No leaf of a second CA has been issued by a PKI for the
  mock, validated or compared with DEMO's profile: the comparison is with the profiles of one
  chain (above).
- **One profile per CA and leaf type.** DEMO issues different users certificates of different
  chains, with an EC or an RSA key and with the common name in different orders. What a leaf
  looks like is the PKI's for the CA it is asked under: the built-in accounts all have the one
  kind of `PKI_CA`, an added account that of the CA it names, and the mock has no setting of
  its own for the key or the name's order. Only the tests' provider builds the others.
- **Timing.** Every session completes after the one configured delay. On DEMO the delay depends on
  the test number (immediately for `NOT_MID_CLIENT` and `DELIVERY_ERROR`, 1.5 to 15 s for the others).
- **A second poll of the same session** does not end the first one with `RUNNING`, as the
  documentation says the service does.
- **The upper bound of `timeoutMs`** is the documentation's figure; no DEMO session runs long enough
  to measure it. The lower bound and the default are as measured.
- **Added accounts have not met a PKI.** The routes of [Adding accounts](#adding-accounts) are
  tested with the tests' own certificates. Whether ee-eid-test-pki issues a leaf for every
  identity number of 11 digits and for every name has not been tried.
- **`ACCOUNTS_FILE` has not run in a container.** The build reads files in its own JVM and
  starts the jar once with a file it refuses. No image was started with a mounted file, and
  `scripts/e2e.sh` installs the chart without one.
- **No release**: [What stands before a release](#what-stands-before-a-release). `devbox run ci`
  lints the `Dockerfile` and renders the chart; it builds no image and has no cluster.
- **No release has run.** Of everything in [`docs/pipeline.md`](docs/pipeline.md) the two
  checks have run, `devbox run ci` and `devbox run e2e`, on pull requests and on `main`; the
  DEMO check once, started by hand; and the publishing job as far as the tag on the image's
  digest. The choice of a version, a chart that names its commit, a digest tagged `vx.y.z`
  and any Renovate run have not. The list is at the end of that page.
- **Not signed.** A published image and chart will carry no signature, no SBOM and no provenance
  attestation.
- **The DEMO check has run once, and not on its schedule.** A run started by hand called DEMO
  from a GitHub runner, DEMO answered, and the verdict was `match`. No scheduled run has been
  made, no run has ended in another verdict, and no `sk-drift` issue has been opened: those
  paths are tested against made-up verdicts only. One differing run counts as drift: nothing
  but the person who reads the issue tells a change of DEMO from one odd answer of a shared
  service.
- **On kind only.** `scripts/e2e.sh` builds the image and
  installs the chart on a kind cluster, where the image starts under the chart's security
  settings. Its `OK` flows and its checks of the certificate are part of every run, with the
  test PKI of `scripts/e2e.sh`. What the chart itself lacks is in its
  [README](helm/mobile-id-mock/README.md#known-limits) and in
  [`CRITERIA.md`](helm/mobile-id-mock/CRITERIA.md).
- **One pod.** Sessions, added accounts and the result a built-in account was given are in
  the memory of the process: a second instance behind the same address breaks status polls, and
  a restart ends every open session, loses every account added over the routes and leaves the
  accounts as the mock starts with them ([Accounts from a file](#accounts-from-a-file)).

## Known differences

Where no fixture holds DEMO's answer, or DEMO does not always give the same one, the answer is the
mock's own choice. These are all of them:

- **The numbers of `GET /version`** are the mock's own: the ISO week its jar was built in, as year,
  week and day of the week, and the minute of that build in Tallinn time. DEMO's line (fixture
  `version`) has the same form with the numbers of SK's deployment, which change whenever SK
  deploys. The form is compared, on the mock and on DEMO, and the numbers are not
  ([ADR 0015](docs/adr/0015-the-version-line-is-compared-by-its-form.md)).
  `src/main/resources/demo-version.txt` keeps the line of the DEMO the fixtures were harvested
  from; the mock does not answer with it.
- **A path that is no route**: 404 with `{"error":"Not found",…}`. So is a path in other letter case.
- **`/metrics`**, like `/health`, `/openapi.json` and `/docs`, is the mock's own, outside `/mid-api`:
  on the mock it is answered ([Metrics](#metrics)), and what DEMO answers there is not known.
- **`/admin/accounts`** is the mock's own as well ([Adding accounts](#adding-accounts)): every
  answer there, the wording of each refusal and a built-in account that can be given another
  result are the mock's choice. So is the CA an added account names: on DEMO the chain of a
  user's certificates is SK's to set. So are the file of accounts a mock starts with
  ([Accounts from a file](#accounts-from-a-file)), its form and each reason it is refused for.
  DEMO's users are SK's to set, and nothing of the kind is in its API.
- **A method a route does not have**: 405 with `Method not allowed: <METHOD>` and no `Allow` header.
  That is DEMO's answer to `GET /certificate` (fixture `error-certificate-method-not-allowed`); for
  every other path and method it is assumed.
- **`HEAD`** of a path that has `GET` is answered as `GET` without the body, also for a session status,
  which holds the poll as `GET` does.
- **A body that cannot be read** (no body, `null`, an array, text that is not JSON, a member that is not
  a string): 400 with `Malformed request body`, and the connection closed as after every 400. DEMO's
  answer is known for `{}` and for absent members.
- **Several faults in one request.** DEMO does not always report the same one: to an empty certificate
  request (`{}`) it has answered `nationalIdentityNumber must not be null` and `relyingPartyName must
  not be null` at different times. The fixture `error-certificate-empty-body` holds the second, and the
  mock always reports that one: it checks `relyingPartyName`, `nationalIdentityNumber`, `phoneNumber`,
  `relyingPartyUUID`, in this order, then the form of the phone and identity numbers, then the
  members of a session request. The order beyond the first is the mock's own.
- **A request without `Content-Type: application/json`** is read as JSON all the same.
- **A body of more than 1 MB**: 413 with `Content Too Large`.
- **A failure inside the mock**, the PKI included: 500 with `Internal error`.
- **A request during the stop**, on a connection that was open before it: 503 with
  `Service unavailable` and `Connection: close` ([Stopping](#stopping)). What DEMO answers while
  it is taken down is not known.
- **`Connection: close`** follows a 400 and nothing else. On DEMO that is so for the answers the
  fixtures hold (200, 400, 401, 404, 405); what it does after a 413 or a 500 is not known.
- **A path with a trailing slash** is the path without it.
- **The length of `displayText`**: DEMO's message says 100 GSM-7 or 50 UCS-2 characters, and the
  fixtures hold one text over each limit. The mock counts septets for GSM-7 (a character of the
  alphabet's extension table, such as `€` or `[`, counts twice; any other once, whether or not the
  alphabet has it) and 16-bit units for UCS-2 (a character outside the Basic Multilingual Plane counts
  twice).
- **`timeoutMs`**: a whole number with or without a sign, however large, is brought into the bounds;
  anything else is 400 with DEMO's message. DEMO's answer is known for `1`, for none and for `abc`.
- **At most 10,000 sessions at a time.** A session is kept for `SESSION_TTL_MINUTES`, and the
  store holds no more than 10,000 of them (`InMemorySessionStore.MAX_SESSIONS`, a fixed number and
  not a setting), so that whoever can reach the mock cannot fill its memory with sessions. Beyond
  that number the oldest session is removed for every one created, never the new one, and the log
  says so ([Sessions in memory](#sessions-in-memory)). A poll for a removed session is answered
  as one for an unknown session, 404 (fixture `error-unknown-session`). What DEMO does with that
  many open sessions is not known.
- **Compression**: the mock never compresses an answer.
- Whatever the HTTP server refuses before the application sees a request (a request line or a header
  it cannot parse) is the server's own answer, not the error body.

## Contributing, security, licence

- **Contributing**: how a change gets in is the organisation's
  [CONTRIBUTING.md](https://github.com/Test-Government/.github/blob/main/CONTRIBUTING.md); the
  rules of this repository are in [`AGENTS.md`](AGENTS.md).
- **Security**: report a vulnerability with "Report a vulnerability" on this repository's
  [Security tab](https://github.com/Test-Government/mobile-id-mock/security), not in a public
  issue. The organisation's
  [SECURITY.md](https://github.com/Test-Government/.github/blob/main/SECURITY.md) says what is in
  scope and what to expect.
- **Licence**: MIT ([`LICENSE`](LICENSE)). The shadow jar (`mobile-id-mock-<version>-all.jar`)
  carries the licence and notice files its dependencies ship, under `META-INF/`; several of them
  have the same entry name, so a tool that unpacks the jar keeps one of each name.
