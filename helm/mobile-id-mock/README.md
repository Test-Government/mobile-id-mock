# mobile-id-mock

Chart version 0.1.0-SNAPSHOT, for mobile-id-mock 0.1.0-SNAPSHOT. Kubernetes >=1.25.0-0.

[mobile-id-mock](https://github.com/Test-Government/mobile-id-mock), a mock of SK's Mobile-ID
REST API, on Kubernetes: one Deployment with one pod, a Service, a ServiceAccount and, when
asked for, a ServiceMonitor. A test tool:
maintained on a best-effort basis, no support promise, never for production.

Licence: MIT, the licence of the repository this chart is part of.

## Before you install

- **A test PKI.** The mock holds no certificate: it fetches them from an
  [ee-eid-test-pki](https://github.com/Test-Government/ee-eid-test-pki) at run time. The chart
  does not deploy that PKI. Run it first and give the chart the address of its management API
  (port 8082) as `pki.baseUrl`. The value is required and has no default: the chart cannot know
  the Service's name, and a wrong guess would show only when the first `OK` flow answers 500.
- **An image.** A chart pulled from the registry runs the image it was published with, by
  digest. A chart from a checkout defaults to
  `ghcr.io/test-government/mobile-id-mock:v<appVersion>`, and a version that ends in `-SNAPSHOT`
  never has an image: name one with `image.repository`, `image.tag` and, better,
  `image.digest`.
- **A PKI that issues Mobile-ID certificates** for an `OK` flow. The repository's README says
  under "Run with the test PKI" what works without one.

## Install

```sh
helm install mid ./helm/mobile-id-mock \
  --set pki.baseUrl=http://eid-test-pki.<namespace>.svc:8082
```

A relying party in the cluster is then configured with
`http://mid-mobile-id-mock.<namespace>.svc:8080/mid-api`. Set `fullnameOverride` to choose the
Service's name. The install notes print the address, and `helm test mid` checks it.

## Configuration

The mock is configured by environment variables, and so is the chart:

| Values | Variables | |
|---|---|---|
| `pki.baseUrl`, `pki.ca`, `pki.timeoutMs` | `PKI_BASE_URL`, `PKI_CA`, `PKI_TIMEOUT_MS` | the connection to the test PKI |
| `config.<NAME>` | `RP_UUID`, `RP_NAME`, `COMPLETION_DELAY_MS`, `SESSION_TTL_MINUTES`, `STOP_TIMEOUT_MS`, `ACCOUNTS_FILE` | under the variable's own name, typed by the schema |
| `extraEnv` | any other | Kubernetes `env` entries, as written |
| none | `PORT` | fixed at 8080 inside the pod; `service.port` is the port others call |

- A key under `config` that is not a variable of the mock is refused when the chart is rendered,
  so a misspelt name does not become a setting that is silently ignored. A key set to `null` is
  left out and the mock uses its own default.
- `extraEnv` is for what the chart does not model: `JAVA_TOOL_OPTIONS`, or a variable of a later
  version of the mock. An entry that names a variable from the table is refused: it would stand
  twice in the pod.
- A change of any of these is a change of the pod template: `helm upgrade` replaces the pod.
  `helm rollback` returns to the previous values the same way. Not so the content of the file
  `config.ACCOUNTS_FILE` names, which is not the chart's
  ([Accounts from a file](#accounts-from-a-file)).
- With `--set`, a value that looks like a number is read as one. Use `--set-string` for a tag or
  a relying party name made of digits: `--set-string image.tag=20261127`.
- The addresses inside a certificate (issuer, CRL, OCSP) are set on the PKI, not here. They have
  to resolve where the relying party validates the certificate.
- The chart renders no Secret and reads none: the mock has no secret setting. `extraEnv` takes a
  `valueFrom.secretKeyRef` should that change.

## One pod

The mock keeps its sessions in the memory of the process. This decides three things:

- **`replicaCount` is 1** (or 0 to stop the mock). The schema refuses more: behind a Service, a
  status poll would reach a pod that does not have the session.
- **An upgrade stops the old pod before it starts the next** (`strategy: Recreate`). A rolling
  update would run two pods for a while and fail in the same way, only less visibly.
- **A rollout, a restart or the loss of the node loses every open session**, and until the next
  pod is ready the Service answers nobody. No setting of the chart changes that: a rollout
  without a lost request needs sessions kept outside the pod, which the mock does not have.
  Roll the mock between test runs, not during one.

Accounts added or replaced over `/admin/accounts` are in the memory of the process as well and
are gone with the pod: a test run sets its accounts again after a rollout, or the mock starts
with them from a file.

### Accounts from a file

`config.ACCOUNTS_FILE` is the absolute path of a JSON file of accounts the mock sets at every
start (the repository's README, "Accounts from a file", has the format). The chart mounts no file and
renders no ConfigMap: the accounts are the deployment's, not the chart's. Create a ConfigMap, or
a Secret where the numbers are not for everybody who can read ConfigMaps in the namespace, and
mount it:

```yaml
config:
  ACCOUNTS_FILE: /accounts/accounts.json
extraVolumes:
  - name: accounts
    configMap:
      name: example-accounts
extraVolumeMounts:
  - name: accounts
    mountPath: /accounts
    readOnly: true
```

- **A file the mock cannot use keeps the pod from starting**: a wrong path, text that is not
  the format, an entry it refuses. The container ends with exit code 1, the pod restarts and
  never becomes ready, and its log has one line that begins `Not started: ACCOUNTS_FILE`.
- **A changed ConfigMap reaches the mock at its next start.** The chart does not know the
  ConfigMap and does not roll the pod for it: restart the Deployment.
- **Not run on a cluster.** The gate renders these values (`ci/all-on-values.yaml`);
  `scripts/e2e.sh` installs the chart without a file.

The mock also keeps each certificate for as long as it runs, and the PKI forgets the
certificates it issued when it restarts. **Restart the mock after the PKI**
(`kubectl rollout restart deployment/<name>`), or it serves certificates the PKI's OCSP
responder does not know.

## Stopping

When the pod is told to stop, the mock stops listening, answers a request that still arrives on
an open connection with 503, and lets its open requests finish. A status poll is answered when its session completes, as always. After `config.STOP_TIMEOUT_MS`
(20 seconds) every poll that still waits is answered `RUNNING`, the answer of a poll whose
`timeoutMs` ran out, and the mock ends. The sessions end with it: a caller that polls again
gets 503 or finds nobody, and after the next pod is ready an unknown session.

- `terminationGracePeriodSeconds` (30) has to be the stop timeout in seconds and 5 more: 2 for
  the last answers to be written and the rest for the JVM to end. The chart refuses to render a
  shorter one, because the kubelet would kill the mock in the middle of an answer.
- A poll can wait for up to 120 seconds (`timeoutMs`), but only for a session that takes that
  long: raise both values when `config.COMPLETION_DELAY_MS` is raised beyond the stop timeout
  and open polls are to end by themselves.
- There is no pause before the stop (no `preStop` hook). A pause lets other pods take the
  traffic over, and this chart runs one pod and stops it before the next starts.

## Security

- The pods meet the Pod Security "restricted" profile, and no value weakens it: not root (the
  image's own user 65532; `security.runAsUser: null` leaves the id to the cluster), no privilege
  escalation, all capabilities dropped, the runtime's default seccomp profile, a read-only root
  file system with `/tmp` as a size-limited `emptyDir`.
- The ServiceAccount has no role, its token is not mounted, and the namespace's Services are
  not injected as environment variables.
- The pod speaks plain HTTP. TLS, authentication and rate limiting, where wanted, belong to
  whatever stands in front of the Service; the chart has no Ingress and no NetworkPolicy.
- Signing or verifying the image is the cluster's matter; the chart offers `image.digest`.

## Metrics

The mock serves its metrics at `/metrics` of its one port, always, in the Prometheus text
format: request rate and latency by route and status (`http_server_requests_seconds`), what it
holds (`mock_sessions_live`, `mock_sessions_evicted_total`, `mock_status_polls_open`), its
requests to the PKI (`mock_pki_requests_seconds`), and the process and the JVM
(`process_cpu_seconds_total`, `process_resident_memory_bytes`, `jvm_*`). The repository's
README, "Metrics", has the table. The chart has two ways to tell a Prometheus about it, both off
by default:

- `metrics.serviceMonitor.enabled: true` renders a ServiceMonitor that selects the mock's
  Service: for a cluster with the Prometheus Operator. Put the labels that Prometheus selects
  its monitors by into `metrics.serviceMonitor.labels`. A cluster without the ServiceMonitor
  type refuses the installation.
- `metrics.podAnnotations.enabled: true` puts `prometheus.io/scrape`, `prometheus.io/port` and
  `prometheus.io/path` on the pod: for a Prometheus that finds its targets by annotations.

Whoever can call the mock can read its metrics: they are on the same port and behind the same
Service, and there is no credential. They hold no identity or phone number and no session id.

## Memory

`resources` is empty by default: the mock has not been load-tested, and the chart does not
offer a figure nobody measured. The image sets `JAVA_TOOL_OPTIONS=-XX:MaxRAMPercentage=75.0`,
so the heap is three quarters of the pod's memory limit, and of the node's memory when there is
no limit. On a shared cluster set `resources.limits.memory`; the install notes say so as long as
it is missing. To size the heap differently, put `JAVA_TOOL_OPTIONS` into `extraEnv`.

The image starts the JVM with `-XX:+ExitOnOutOfMemoryError`, on its command line and not in
`JAVA_TOOL_OPTIONS`, so `extraEnv` cannot drop it: a mock that runs out of heap ends, and the
kubelet starts the container again. Its sessions are lost, as with any restart.

## Behind a registry mirror

Only the image's repository changes, and the `helm test` pod follows it:

```yaml
image:
  repository: <mirror>/test-government/mobile-id-mock
  digest: sha256:<digest of the release>
  pullSecrets:
    - name: <secret>
```

## Versions

- The chart has no version of its own: `version` and `appVersion` are the mock's version and
  change in the commit that changes the mock's. Chart `x.y.z` runs image `vx.y.z`.
- The version in the repository always ends in `-SNAPSHOT`. No image has such a tag: with the
  chart from a checkout, name the image.
- Every merge to `main` that passes its checks is published as the next version: chart `x.y.z`
  with image `vx.y.z` and its digest as the defaults.
- A published chart has its image's digest as the default of `image.digest`.
- A version has no git tag and no release notes. A published chart names the commit it was
  built from, as the annotation `org.opencontainers.image.revision` in its `Chart.yaml`:
  `helm show chart oci://ghcr.io/test-government/charts/mobile-id-mock --version x.y.z`. Its
  image has a label of the same name with the same commit.
- The values are a contract. A key that is renamed or removed is named in the title of the
  pull request that does it and raises the minor version while the version is `0.y.z`, the
  major one after. Nothing lists such changes per version: what changed between two versions
  is the history of `helm/mobile-id-mock/values.yaml` between their two commits.
- The repository's README says under "What stands before a release" whether a version exists
  yet; until one does, the chart is installed from a checkout of the repository.

## Values

Generated by [helm-docs](https://github.com/norwoodj/helm-docs) from the comments in
`values.yaml`: edit the comments, run `helm-docs --chart-search-root helm`, commit both. The
gate fails when this file is not what helm-docs writes. `values.schema.json` refuses unknown
keys, also under `image`, `pki`, `config`, `service`, `metrics`, `serviceAccount`, `probes`,
`security`, `tmp` and `tests`.

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Affinity of the mock's pod. |
| config.ACCOUNTS_FILE | string | `""` | Absolute path, inside the container and without white space, of a JSON file of accounts the mock starts with; empty for none. The chart mounts no file: put the file's ConfigMap or Secret into `extraVolumes` and `extraVolumeMounts`. A path without a usable file keeps the pod from starting, and its log says why. |
| config.COMPLETION_DELAY_MS | int | `1000` | Milliseconds from the creation of a session to its completion. A status poll waits until then. |
| config.RP_NAME | string | `"DEMO"` | The relying party name the mock accepts, in any letter case. |
| config.RP_UUID | string | `"00000000-0000-0000-0000-000000000000"` | The relying party UUID the mock accepts, compared case-sensitively. |
| config.SESSION_TTL_MINUTES | int | `5` | Minutes a session is kept in memory after it was created. The mock holds at most 10,000 sessions, a fixed number: beyond it the oldest session is removed for every one created, a status poll for a removed session is answered 404 like one for an expired session, and the mock's log has a `WARN` line with the number removed, at most one in 10 seconds. A load test that creates more than 10,000 sessions within this time should lower it. |
| config.STOP_TIMEOUT_MS | int | `20000` | Milliseconds open requests get to finish once the pod is told to stop. A status poll that still waits when they are up is answered `RUNNING`. `terminationGracePeriodSeconds` has to cover it. |
| extraEnv | list | `[]` | Further environment variables of the mock's container, as Kubernetes `env` entries (`name` with `value` or `valueFrom`): `JAVA_TOOL_OPTIONS`, or a variable of a later mock that the chart does not know yet. A name the chart sets itself is refused. |
| extraVolumeMounts | list | `[]` | Extra volume mounts of the mock's container. |
| extraVolumes | list | `[]` | Extra volumes of the mock's pod. |
| fullnameOverride | string | `""` | Replaces the whole object name (default: the release name, with the chart name appended unless it already contains it). Set it when other configuration has to name the Service. |
| image.digest | string | `""` | Image digest (`sha256:` and 64 hexadecimal digits). When set, the reference is `repository:tag@digest` and the digest decides what runs. |
| image.pullPolicy | string | `"IfNotPresent"` | When the kubelet pulls the image. |
| image.pullSecrets | list | `[]` | Names of the pull secrets, as `- name: <secret>`. Used by the mock's pod and the `helm test` pod. |
| image.repository | string | `"ghcr.io/test-government/mobile-id-mock"` | The mock's image. Behind a registry mirror only this changes. |
| image.tag | string | `v` + appVersion | Image tag. Empty means `v` + the chart's appVersion: chart `x.y.z` runs image `vx.y.z`. `latest` is refused. |
| metrics.podAnnotations.enabled | bool | `false` | Put `prometheus.io/scrape`, `prometheus.io/port` and `prometheus.io/path` on the mock's pod: for a Prometheus that finds its targets by these annotations, where there is no ServiceMonitor type. |
| metrics.serviceMonitor.enabled | bool | `false` | Render a ServiceMonitor (`monitoring.coreos.com/v1`) that selects the mock's Service: for a cluster with the Prometheus Operator. Without that custom resource type in the cluster the installation fails; use `metrics.podAnnotations` there. |
| metrics.serviceMonitor.interval | string | `""` | How often Prometheus scrapes, for example `15s`. Empty: that Prometheus's own interval. |
| metrics.serviceMonitor.labels | object | `{}` | Extra labels of the ServiceMonitor: the ones the Prometheus selects its monitors by, for example `release: <name of the Prometheus release>`. |
| metrics.serviceMonitor.scrapeTimeout | string | `""` | How long one scrape may take, for example `10s`. Empty: that Prometheus's own timeout. |
| nameOverride | string | `""` | Replaces the chart name in object names and labels. |
| nodeSelector | object | `{}` | Node selector of the mock's pod and the `helm test` pod. |
| pki.baseUrl | string | `""` | REQUIRED. The management API of the ee-eid-test-pki the mock gets its certificates and keys from (`PKI_BASE_URL`), for example `http://<pki service>.<namespace>.svc:8082`. There is no default: the chart cannot know the name of that Service, and a wrong guess shows only when the first `OK` flow answers 500. |
| pki.ca | string | `"community-eidq2021e"` | The issuing CA of the leaves in that PKI (`PKI_CA`). |
| pki.timeoutMs | int | `10000` | Timeout in milliseconds of every call to the PKI, for connecting and for each answer (`PKI_TIMEOUT_MS`). |
| podAnnotations | object | `{}` | Annotations of the mock's pod. With `metrics.podAnnotations.enabled` the three `prometheus.io/` keys are the chart's, and one of them here is refused. |
| podLabels | object | `{}` | Extra labels of the mock's pod and the `helm test` pod. |
| priorityClassName | string | `""` | Priority class of the mock's pod. |
| probes.liveness.enabled | bool | `true` | Restart the container when the mock stops answering. |
| probes.liveness.failureThreshold | int | `3` | Failed attempts before the container is restarted. |
| probes.liveness.periodSeconds | int | `10` | Seconds between attempts. |
| probes.liveness.timeoutSeconds | int | `2` | Seconds one attempt may take. |
| probes.path | string | `"/health"` | The path all three probes call on the container's port. The mock answers it as soon as it listens, with or without the PKI. |
| probes.readiness.enabled | bool | `true` | Take the pod out of the Service while the mock does not answer. |
| probes.readiness.failureThreshold | int | `3` | Failed attempts before the pod is not ready. |
| probes.readiness.periodSeconds | int | `5` | Seconds between attempts. |
| probes.readiness.timeoutSeconds | int | `2` | Seconds one attempt may take. |
| probes.startup.enabled | bool | `true` | Hold the other probes back until the mock answers once. |
| probes.startup.failureThreshold | int | `30` | Attempts before the container is restarted. With `periodSeconds` this is the start-up budget: 60 seconds by default, far more than a JVM needs to open a port; it has not been measured on a loaded node. |
| probes.startup.periodSeconds | int | `2` | Seconds between attempts. |
| probes.startup.timeoutSeconds | int | `2` | Seconds one attempt may take. |
| replicaCount | int | `1` | Number of pods: 1, or 0 to stop the mock. More is refused, because sessions are kept in the memory of the pod that created them. |
| resources | object | `{}` | Requests and limits of the mock's container. Empty by default: the mock has not been load-tested, so the chart has no figure to offer. The JVM takes three quarters of the memory limit as its heap, and of the node's memory when there is no limit: set `limits.memory`. |
| security.runAsGroup | int | `65532` | Group id of the process, as `runAsUser`. |
| security.runAsUser | int | `65532` | User id of the process. The default is the image's own user (`USER` in the Dockerfile). `null` leaves the choice to the image or to the cluster. |
| service.annotations | object | `{}` | Annotations of the Service. |
| service.nodePort | string | `nil` | Fixed node port, used only when `type` is `NodePort`; empty lets the cluster choose. |
| service.port | int | `8080` | Port of the Service. The container always listens on 8080. |
| service.type | string | `"ClusterIP"` | Service type. |
| serviceAccount.annotations | object | `{}` | Annotations of the created ServiceAccount. |
| serviceAccount.create | bool | `true` | Create a ServiceAccount for the pod. It has no role and its token is not mounted. |
| serviceAccount.name | string | `""` | Name of the ServiceAccount. Empty: the chart's full name when `create` is true, else `default`. |
| terminationGracePeriodSeconds | int | `30` | Seconds between the stop signal and the kill. At least `config.STOP_TIMEOUT_MS` in seconds and 5 more, or the chart refuses to render: the mock would be killed while it still answers its open status polls. |
| tests.enabled | bool | `true` | Render the `helm test` pod: it calls `/health` and `/mid-api/version` through the Service. It exists only while `helm test` runs. |
| tests.image.digest | string | `""` | Digest of that image. |
| tests.image.repository | string | `""` | Image of the `helm test` pod; it must contain `wget`. Empty: the mock's own image reference, whole, so that a mirror needs no second image. |
| tests.image.tag | string | `""` | Tag of that image. Required with `repository`, unless `digest` is set. `latest` is refused. |
| tmp.sizeLimit | string | `"64Mi"` | Size limit of the `emptyDir` mounted at `/tmp`, the only writable path. The mock writes no file; the JVM keeps a small performance-data file there. |
| tolerations | list | `[]` | Tolerations of the mock's pod and the `helm test` pod. |
| topologySpreadConstraints | list | `[]` | Topology spread constraints of the mock's pod. |

## Check an installation

```sh
helm test mid                  # a pod that asks the Service for /health and /mid-api/version
kubectl port-forward service/mid-mobile-id-mock 8080:8080 &
curl http://localhost:8080/health             # {"status":"ok"}
curl http://localhost:8080/mid-api/version    # a version line in the form of DEMO's, of the mock's build
```

The `helm test` pod runs `wget` from the mock's own image, without a shell, so a cluster
behind a mirror needs no second image. `tests.image` names another image that has `wget`.

`scripts/e2e.sh` in the repository installs the chart on a local
[kind](https://kind.sigs.k8s.io/) cluster next to the test PKI and checks it from outside the
pod (`devbox run e2e`; it needs Docker).

## Known limits

- **One pod, sessions in memory**: see [One pod](#one-pod). No rollout without lost requests,
  no PodDisruptionBudget, no autoscaling.
- **A chart from a checkout names its own image**: only a published chart `x.y.z` has an image
  behind its defaults.
- **Nothing is signed**: no signature, SBOM or provenance comes with the image or the chart.
- **Checked on kind only.** The gate renders, validates and unit-tests the chart;
  `scripts/e2e.sh` installs it for every pull request, into an enforced "restricted" namespace
  of a kind cluster, where the image starts with a read-only root file system and the
  `helm test` pod passes. No check of this repository installs it on another kind of cluster.
  The `OK` flows are part of every run of the script.
- **The `helm test` pod depends on `wget` in the mock's image**, which is there because the
  image's base has it, not because the mock needs it.
- **No resource defaults**, see [Memory](#memory).
- **The stop was not watched on a cluster.** The mock's tests show that it finishes its open
  requests when it is stopped ([Stopping](#stopping)); that the kubelet's signal reaches the JVM
  in the pod has not been shown.
- **No alert rule and no dashboard.** The chart can have the mock scraped
  ([Metrics](#metrics)); what to alert on and how to draw it is left to whoever runs the test.
  No check of this repository has a Prometheus scrape the pod: the ServiceMonitor's form is
  unit-tested, and the gate does not validate it against the Prometheus Operator's schema.
- **No Ingress, NetworkPolicy, TLS, authentication or persistence.** The mock's only outgoing
  connection is to the PKI's management API.
- **The test PKI is not part of the chart.** It has a chart of its own,
  `oci://ghcr.io/test-government/charts/ee-eid-test-pki`, whose pod meets the "restricted"
  profile as well.
- [`CRITERIA.md`](CRITERIA.md) lists what the chart is held to and where it falls short.
