# What this chart is held to

The criteria this chart is held to are the ones listed in this file, each with its state:

- **met**: the named test or gate proves it. Tests are cases of the helm-unittest suites in
  [`tests/`](tests) (`suite: "case"`); gates are steps of `scripts/chart.sh`, which
  `devbox run ci` runs (`gate: "step"`); what needs a cluster is a step of `scripts/e2e.sh`,
  which the `e2e` workflow runs on every pull request (`e2e: "step"`).
- **n.a.**: does not apply to this chart, with the reason.
- **not met**: with the reason and what would meet it. A criterion whose only proof is what the
  publishing workflow does when it releases is not met: **no release has been made** (the
  repository's README, "What stands before a release").

A change to the chart keeps this file true in the same commit.

## A. Place, identity, version

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| A1 | The chart is in the application's repository as `helm/<name>`, `apiVersion: v2`, an application chart | met | gate: "ct lint" (reads `Chart.yaml` from `helm/`) |
| A2 | `Chart.yaml` says what the chart is and how far it is supported, and has a lowest Kubernetes version, keywords, `home` and `sources` | met | gate: "Chart.yaml says what the chart is, how far it is supported and where it comes from" (the description with its support statement, `kubeVersion`, an entry under `keywords` and under `sources`, `home`); "helm lint --strict" and "kubeconform" at the lowest version named |
| A3 | Chart `version` and `appVersion` are the application's version; the chart has no releases of its own | met | gate: "version and appVersion are the mock's version" |
| A4 | A gate fails when they differ; the version-increment check of chart-testing is off for that reason | met | the same gate; `ci/ct.yaml` |
| A5 | A build that is not a release gets one identifier, used as image tag and chart version, made at build time and never committed | n.a. | There is no such build: every push to `main` that passes is a release, `vx.y.z` as image tag and `x.y.z` as chart version, found by `scripts/publish.sh` at build time and committed nowhere (`scripts/publish-test.sh`, the cases "version: …"). A pull request's build is published nowhere |
| A6 | The values keys are a contract: a renamed or removed key is named in the release notes | not met | There are no release notes: a release is an image tag and a chart version in the registry, with no git tag and no GitHub release (`docs/adr/0011-a-merge-to-main-is-a-release.md`). What holds is a rule, not a check (README, "Versions"): the pull request that renames or removes a key says so in its title and raises the minor version. A consumer is told nowhere in words: a published chart names its commit (gate: "a published package names the commit it was built from"), and the history of `values.yaml` between the commits of two versions is where the change is found. A list of changed keys per version in the chart's README, written by the pull request that changes one, meets it |
| A7 | A gate renders the values of the previous release against the chart and fails on a key that is gone | not met | No release exists. Keeping the released `ci/*-values.yaml` and rendering them meets it |
| A8 | `values.yaml` has fixed sections, so a later value has a place without a rename | met | `values.yaml`; each section is closed by the schema (the cases "refuses an unknown key under …") |
| A9 | The chart is under the repository's licence and its README says so | met | README, first lines. The repository puts no licence header into files |

## B. Neutral, installable anywhere

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| B1 | The defaults and an image install on a plain cluster; every optional object is off; no object of a custom resource type is rendered | met | e2e: "helm install --wait into that namespace", on a kind cluster that has nothing but the test PKI, with the image the script built. Not the defaults alone: `e2e/values.yaml` adds the PKI's address, a short `pki.timeoutMs`, a NodePort Service with a fixed node port and `fullnameOverride`. Every optional object is off and no object of a custom resource type is rendered (gate: "the chart renders a Deployment, a Service, a ServiceAccount, the helm test Pod and no other kind"; the one such object the chart has, the ServiceMonitor, is behind `metrics.serviceMonitor.enabled`, gate: "with everything switched on a ServiceMonitor is the one kind more"; the `helm test` pod exists only while `helm test` runs). One exception by decision: `pki.baseUrl` is required and has no default (D3) |
| B2 | No fact of an environment: every name is a value with a neutral default, and examples use placeholders | met | By reading, no gate: `ci/` and `tests/` name `example.invalid` only |
| B3 | No overlay of an environment in the chart's directory, and a gate that fails when one appears; the local cluster's overlay is outside | met | gate: "ci/ holds the gate's overlays and nothing else"; `e2e/values.yaml` |
| B4 | A real deployment is reproduced by values alone, without patching a template | not met | Not shown: no check of this repository reproduces somebody's deployment, and `scripts/e2e.sh` installs the chart with a values file of its own. The first consumer that replaces its own manifests by this chart, by values alone, shows it |
| B5 | The chart's defaults are the application's own; the files in `ci/` are for the gates and say so | met | gate: "the chart's environment is the mock's" (against the README's configuration table); the first line of each file |
| B6 | `nameOverride` and `fullnameOverride` | met | deployment: "takes fullnameOverride as the whole name", "takes nameOverride into the name and the selector"; service: "is named by fullnameOverride, …" |
| B7 | Pass-throughs for what the chart does not model: environment, volumes and mounts, pod labels and annotations, node selector, tolerations, affinity, topology spread | met | deployment: "appends extraEnv as it is written, …", "passes placement, labels, annotations and extra volumes through". Extra containers are left out: each would have to meet the security profile |

## C. Image

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| C1 | Repository, tag (empty: from `appVersion`), digest, pull policy, pull secrets; never a fallback to a floating tag | met | deployment: "runs the image tagged v + appVersion …", "appends a digest to the tag", "takes a mirror's repository, …", "never renders the tag latest, …", "refuses the tag latest", "refuses a digest that is not sha256 …" |
| C2 | Every other image the chart runs is set the same way and none is written into a template | met | helm test pod: "takes an image of its own by repository, tag and digest", "refuses an image of its own without a tag or a digest", "refuses the tag latest for an image of its own", "follows the mock's image behind a mirror, …" |
| C3 | An image reference that cannot work is called out | met | By a warning, not a refusal: install notes: "warns that a version between releases has no published image" |
| C4 | The image runs as a numeric user that is not root, with a read-only root file system and a writable `/tmp` | met | The chart asks for exactly that (E1, E2) and its default user is the image's (gate: "the default user is the image's"). e2e: "helm install --wait into that namespace" ends with one pod, ready and never restarted, whose process has uid 65532 and whose container is set to a read-only root file system, and it looks again after the upgrade, the rollback and the restart. No check writes to `/tmp` or tries the root file system: that the JVM comes up with `/tmp` as its only writable path is what is seen |
| C5 | The image is scanned for known vulnerabilities per build and per release | not met | The "per build" half holds, the "per release" half is written and no release has been made. e2e: "scan the image for known vulnerabilities" scans the image a pull request builds with Grype (`scripts/image-scan.sh`: fails on High and Critical with a published fix; accepted findings in `e2e/grype.yaml`, each with a date and a reason, which `devbox run ci` checks). It scans one platform, the runner's. `scripts/publish.sh` scans each of the two platforms of the digest it pushed, before that digest gets its tag `vx.y.z` (`scripts/publish-test.sh`, "release: the scan fails"). The first release meets it |

## D. Configuration

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| D1 | All configuration comes through values; the application's own settings are passed under their own names, as a map that merges key by key | met | deployment: "sets the port, the PKI and the mock's settings with the mock's defaults", "passes config through under the mock's own variable names", "leaves a setting to the mock when its key is removed". One exception by decision: the accounts the mock starts with are a file of the deployment, a ConfigMap or a Secret it mounts with `extraVolumes`, and the values hold its path only (`config.ACCOUNTS_FILE`, empty by default; `docs/adr/0013-accounts-from-a-file-at-start.md`). The numbers of a deployment are not to stand in a values file |
| D2 | The schema knows the application's settings, and a gate fails when chart and application disagree | met | deployment: "refuses a config key that is not a variable of the mock", "refuses a config value of the wrong type"; gate: "the chart's environment is the mock's" (against `MockConfig.java`) |
| D3 | What the chart owns cannot be dropped or doubled by the user's configuration | met | deployment: "refuses an extraEnv entry that names a variable the chart owns", "… that names the port", "… that names a config variable, also a removed one", "refuses to render without pki.baseUrl and says what it is" |
| D4 | No secret in values or environment; the chart renders no Secret | met | The chart renders no Secret in any variant (gate: "the chart renders a Deployment, a Service, a ServiceAccount, the helm test Pod and no other kind"), and pull secrets are named, never carried. That no value is a secret is by reading, no gate: the mock has no secret setting and no section of the schema has a key for one (I1). `extraEnv` is passed through as written: a secret would go there as a `valueFrom.secretKeyRef` (README, "Configuration") |
| D5 | A change of configuration replaces the pod, and the README says what does and how to go back | not met | For every value it holds: the values are the pod template's environment, and the chart has no ConfigMap of its own to take a checksum of: deployment: "sets the port, the PKI and the mock's settings …"; README, "Configuration". Not for the file `config.ACCOUNTS_FILE` names: it is the deployment's, the chart does not know its ConfigMap, and a change of it reaches the mock only when somebody restarts the Deployment (README, "Accounts from a file"). A value that names that ConfigMap or Secret, with a checksum of its content read by `lookup` in the pod's annotations, would meet it for an installation on a cluster; `helm template` cannot look anything up |
| D6 | The chart sets no time zone | met | deployment: "sets the port, the PKI and the mock's settings …" holds the whole environment |

## E. Pod security

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| E1 | The pod meets the Pod Security "restricted" profile: not root, the runtime's seccomp profile, no privilege escalation, no capability, a read-only root file system | met | deployment: "meets the Pod Security restricted profile with the image's own user", "has no switch that weakens the profile", "refuses to run as root" |
| E2 | Writable paths are named: `/tmp` is an `emptyDir` whose size limit is a value | met | deployment: "has /tmp as its only volume, an emptyDir with a size limit", "takes another size limit for /tmp" |
| E3 | The chart's own ServiceAccount, without a role; no token is mounted | met | serviceaccount: "is the chart's own account, without a mounted token"; deployment: "mounts no ServiceAccount token and takes no Service as environment" |
| E4 | The namespace's Services are not injected as environment variables | met | the same deployment case |
| E5 | One process per container; no host path, host namespace or privilege | met | deployment: "meets the Pod Security restricted profile …" (one container, no host namespace), "has /tmp as its only volume, …" |
| E6 | The `helm test` pod meets the same profile, written out in its template | met | helm test pod: "meets the Pod Security restricted profile, spelled out" |
| E7 | The chart installs without a refusal or a warning into a namespace that enforces the profile | not met | Half of it: no refusal. The namespace enforces the profile (`e2e/namespaces.yaml`), e2e: "the namespace refuses a pod that breaks the restricted profile" shows that it does refuse, and the chart's pods are then admitted (e2e: "helm install --wait into that namespace", "helm test"). No check reads a warning: it is in the log for a person. A step that fails on a Pod Security warning in the output of `helm install` meets it |

## F. Probes, stopping, resources, scaling

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| F1 | Start-up, readiness and liveness probes, each with a switch, with the path and the timings as values and a stated start-up budget; ready means able to answer, whatever a peer does | met | deployment: "probes the health path on the container port, three ways", "switches each probe off by itself", "switches the readiness probe off", "takes a path and timings for the probes". The budget is in `values.yaml`, unmeasured. `/health` does not ask the PKI (the mock's `HealthCheckSpec`) |
| F2 | The probes use the port that serves traffic; a metrics port is separate and not exposed | not met | The first half holds. The second does not, by decision: the mock has one port, `/metrics` is on it and so behind the Service, and whoever can call the mock can read them (README, "Metrics"). They hold no identity, phone number or session id (the mock's `MetricsSpec`: "a label never holds what a caller wrote …"). A second listener in the mock, left out of the Service, meets it |
| F3 | A graceful stop: a pause before the stop, a time for open requests, and a termination grace period longer than both, refused otherwise | met | With one part left out by decision: no pause before the stop, because one pod that is stopped before the next starts has nobody to hand its traffic to (README, "Stopping"). The mock stops listening, lets its open requests finish for `STOP_TIMEOUT_MS` and then answers the polls that still wait (the mock's `GracefulStopSpec`), and it does so on the signal a container gets (the mock's `JarStopSpec`: the built jar as a process, a poll open, SIGTERM). deployment: "gives the pod 30 seconds to stop, which covers the mock's stop timeout", "refuses a termination grace period that does not cover the stop timeout", "refuses a stop timeout the termination grace period does not cover", "holds the grace period against the mock's own stop timeout when the key is removed"; gate: "the grace period's guard has the mock's stop timeout". Shown in the mock's tests, in a process and not in a pod: `scripts/e2e.sh` has no open poll when it replaces the pod |
| F4 | Default resources with a memory limit and no CPU limit; the JVM sized by the limit, ending on an out-of-memory error; the behaviour documented | not met | One part is missing: there are no default resources, because nothing was measured. A load test gives the figures. The rest holds: the JVM follows the limit and ends on an out-of-memory error (the image; gate: "the image ends the JVM when it is out of memory"), README, "Memory", says so, and meanwhile install notes: "warns when there is no memory limit" |
| F5 | A PodDisruptionBudget when there is more than one pod; spread over nodes | n.a. | One pod (F7) |
| F6 | Autoscaling as an option, its signal taken from a load test | n.a. | One pod |
| F7 | The number of pods the application can run as is enforced | met | deployment: "runs one pod and replaces it by stopping it first", "refuses a second replica", "can be stopped with zero replicas" |
| F8 | A changed runtime default comes with its measured cost | n.a. | The chart sets no runtime default |

## G. Network

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| G1 | Service type from a closed set, the port, and a fixed node port that is used only by a NodePort Service | met | service: all cases, among them "sets a node port only for a NodePort Service", "refuses a Service type outside the three" |
| G2 | Ingress or a Gateway API route as an option | n.a. | The mock is called inside the cluster or through a node port |
| G3 | A NetworkPolicy as an option, off by default: who may call, and out only to DNS and what the application needs | not met | Left out. An optional policy that lets the named callers in and DNS and the PKI's management port out meets it |
| G4 | TLS, authentication and rate limiting belong to what stands in front, and the README says so | met | README, "Security" |

## H. Monitoring

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| H1 | Scrape configuration, alert rules with runbooks and tests, a dashboard: optional, off by default, checked against what the application publishes | not met | The scrape configuration is there, twice, each off by default: servicemonitor: "is not rendered by default", "selects the mock's Service and scrapes /metrics on its http port", "takes an interval, a scrape timeout and the labels a Prometheus selects by"; deployment: "has no Prometheus annotation by default", "marks the pod for a Prometheus that reads annotations". The path is held to the mock's (gate: "the chart scrapes the path the mock serves its metrics at"), and what the mock publishes there is its own `MetricsSpec` and e2e: "/metrics has counted what this pod was asked, …". Missing: alert rules and a dashboard; a ServiceMonitor validated against the Prometheus Operator's schema (the gate skips the kind) and a Prometheus that scrapes the pod |

## I. Schema and refusals

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| I1 | A values schema; the root and every object the chart owns refuse unknown keys; closed sets are enumerations; digests, quantities, paths and addresses have patterns | met | deployment: "refuses an unknown key at the root", "… under image", "… under pki", "refuses a config key …", "refuses a pull policy …", "refuses a size limit that is not a quantity", "refuses a probe path that is not absolute", "refuses an accounts file whose path is not absolute", "refuses a pki.baseUrl that is not an http address"; service, serviceaccount, helm test pod: "refuses an unknown key under …" |
| I2 | The schema lets the chart be a subchart | met | deployment: "accepts the keys a parent chart adds to a subchart" |
| I3 | A rule the schema cannot state is a refusal in a template, whose message names the value and what to do | met | The `fail` calls in `templates/_helpers.tpl` |
| I4 | Every refusal has a unit test that expects it | met | gate: "every refusal written in a template has a unit test"; the schema's refusals are the cases named "refuses …" |
| I5 | The README says when to use `--set-string` | met | README, "Configuration"; deployment: "refuses a relying party name that was read as a number" |

## J. Tests and gates

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| J1 | `helm lint --strict` for every variant of the values, with a fixed Kubernetes version | met | gate: "helm lint --strict, …", four variants, two versions |
| J2 | The rendered objects of the same variants are validated strictly against the Kubernetes API of a fixed version; a missing variant is an error | met | gate: "helm template \| kubeconform -strict, …"; gate: "ci/ holds the gate's overlays and nothing else" |
| J3 | `ci/` holds the defaults, everything on, everything off, and the chart-testing configuration | met | `ci/`; gate: "ct lint". `default-values.yaml` is not empty: it carries the one value without a default |
| J4 | A unit-test suite per template and one for the install notes, with a fixed version so that it tests the templates | met | gate: "helm unittest"; `tests/*_test.yaml` |
| J5 | The install notes print the image, warnings, how to reach the service for the Service type, and the test command, and are tested | met | install notes: all cases |
| J6 | A `helm test` pod that calls the application through the Service, with a switch | met | helm test pod: "is a hook pod that asks the Service for the health and the version, …", "has labels of its own, so that neither the Service nor a query for the mock's pods selects it", "is not rendered when switched off". That it passes on a cluster is J8 |
| J7 | The package leaves the gate's and the tests' files out | met | gate: "the package holds the chart and not its tests" |
| J8 | Installed on a local cluster in a namespace that enforces the security profile: ready within the start-up budget, `helm test` passes, real requests are answered | met | e2e: "the namespace refuses a pod that breaks the restricted profile", "helm install --wait into that namespace" (ready, and never restarted, which a start-up budget that ran out would have caused), "helm test", "/health and /mid-api/version", "one flow per failure account", "request validation". The requests come from outside the pod, through a node port. The same runs make the `OK` flows: e2e: "OK flows with certificates of the test PKI" |
| J9 | Upgrade and rollback are rehearsed on a local cluster | not met | e2e: "helm upgrade, then helm rollback" rehearses it with this chart twice: revision 2 changes one setting, revision 3 is revision 1 again, and after each the pod is sound and answers. An upgrade from a released chart is missing: no release exists to upgrade from |
| J10 | No request is lost while the application is rolled out | not met | Cannot be met while sessions are in the pod's memory: a rollout ends every open session and leaves a gap. README, "One pod". Sessions kept outside the pod, in the mock, would open the way |
| J11 | The application's behaviour without its peer is tested on a cluster | met | e2e: "the test PKI stopped: the mock answers 500 with its fixed body and stays live" (500 with the error body, the mock's log names the PKI, `/health` still 200, a failure account still answered, the pod neither restarted nor unready) |
| J12 | The README is generated from the values' comments and a gate fails when it is stale | met | gate: "README.md is what helm-docs writes" |
| J13 | One command runs every gate, the same on a laptop and in CI, and CI calls only that | met | `.github/workflows/ci.yml` and `e2e.yml`, and the jobs `ci` and `e2e` of `publish.yml`, call the organisation's shared job and nothing else, and that job runs `devbox run ci` or, told so, `devbox run e2e`. The first two run on pull requests (J14), and those two jobs of `publish.yml` on a push to `main`. `devbox run ci` is every gate that needs no cluster, `devbox run e2e` the rest. Not the same everywhere: `devbox run e2e` takes Docker from the machine it runs on. The publishing job calls `scripts/publish.sh`, which is no gate of a pull request |
| J14 | The gates run on every pull request | met | `.github/workflows/ci.yml` and `e2e.yml` run on every pull request, without a path filter, and report there as `ci / ci` and `e2e / ci`. Whether the checks are required to merge is the organisation's ruleset |
| J15 | The tools have fixed versions | met | `devbox.lock` for every tool devbox installs; the Kubernetes versions in `scripts/chart.sh`; the test PKI by the version of its chart in `scripts/e2e.sh`, which runs its image by digest. The node image of the kind cluster by tag and digest in `e2e/kind-cluster.yaml`, held to the kind of `devbox.lock` (gate: "the node image of the e2e cluster is written for the kind in devbox.lock"). In the jobs written here (publishing, the DEMO check) the devbox CLI by version and by the checksum of its binary, and in `scripts/publish.sh` the BuildKit image by version and digest (gates in `scripts/publish-test.sh`). Not fixed: Docker, which `devbox run e2e` needs, and its buildx, which publishing needs, are the machine's own in whatever version it has; the organisation's shared job, which runs `ci` and `e2e`, installs the latest devbox CLI; Nix itself is installed by the action in the version of the day |
| J16 | The templates were reviewed for defects, conventions and security before they are handed over | not met | The review of the pull request that brings the chart |

## K. Documentation

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| K1 | Every value has a comment that says what it does and why its default is what it is | met | gate: "README.md is what helm-docs writes" fails on a value without a description |
| K2 | The README goes from what the chart is, what it needs and how to install it, through configuration and versions, to the values, a way to check an installation and the known limits | met | By reading |
| K3 | The README says how far the chart is supported | met | README, first paragraph |
| K4 | The README lists what the chart does not do | met | README, "Known limits" |
| K5 | The application's own documentation points to the chart and does not repeat it | met | The repository's README, "On Kubernetes" |
| K6 | The release that brings the chart says so in its notes | not met | A release has no notes, and there has been no release. Every release brings the chart, the first one included, and the summary of its run names the chart and its version; nothing a consumer reads says that the first version is the first with a chart |
| K7 | A paragraph on recovery and a list for hardening | n.a. | Nothing to recover: no state outlives the pod. What is fixed and what is left to the cluster: README, "Security" |

## L. Publishing

| # | Criterion | State | Proof, or what is missing |
|---|---|---|---|
| L1 | The chart is published as an OCI artifact, `oci://ghcr.io/test-government/charts/mobile-id-mock`, public; chart `x.y.z` runs image `vx.y.z` | not met | Written, and no release has been made. `scripts/publish.sh` pushes chart `x.y.z` to that address for every push to `main` that passes, with image `vx.y.z` at the built digest as its default (gate: "a published package runs the image it was built with, by digest"; deployment: "runs the image tagged v + appVersion …"), and fails when the chart cannot be pulled without a login. A new package may come out private: an owner makes it public in the package's settings |
| L2 | Images have a release tag that never moves and a tag per build of the default branch; nothing relies on `latest` | not met | Written, and no release has been made. Every build of `main` that is published is a release, so the two tags are one: `scripts/publish.sh` puts `vx.y.z` on the digest after the scan and the install on kind; it passes over a number whose tag or chart exists instead of writing it, takes only the registry's "no such manifest" for "does not exist", and writes no `latest` or other floating tag (`scripts/publish-test.sh`, the cases "version: …" and "release: …", against stand-ins for the registry). The chart never renders `latest` and refuses it as a value (C1) |
| L3 | Nothing is published before the mock's own condition for publishing holds: a scheduled comparison with SK's DEMO service | not met | `scripts/publish.sh` runs `scripts/drift-gate.sh` before it logs in to the registry, and the gate passes only on a newest verdict that is a match, at most 8 days old, for the same fixtures and the same probe code, from a run of `main` that worked, with no `sk-drift` issue open (`scripts/drift-test.sh`, the cases "gate: …" and "runs: …", against made-up verdicts and a stand-in for `gh`). Before that stands the switch, which is open and at 0 publishes nothing (`scripts/publish-test.sh`, "switch: closed, …"). The gate has refused once, when no run of the check existed, and has passed on a `match` left by a run of the check that a person started. The schedule has not fired: the first scheduled run whose verdict the gate reads meets it |
| L4 | Publishing runs for a push only, once, never started by hand from a branch | not met | Written, and the script's half is tested: `.github/workflows/publish.yml` starts on a push to `main` and on nothing else, has no `workflow_dispatch`, and its publishing job runs in this repository for `github.event_name == 'push' && github.run_attempt == 1` on `main`; `scripts/publish.sh` checks the same again (`scripts/publish-test.sh`: "workflow: publish.yml starts on a push to main and on nothing else", "refused in a fork", "refused for an event that is no push", "refused on a second attempt", "refused on a branch", "refused on a tag"). No tag publishes, and no job of the workflow can make one ("workflow: no job of publish.yml can write the repository"). No re-run has been made, so the first-attempt condition of the workflow is read, and linted by actionlint and zizmor, and not shown. The re-run of a push to `main` meets it |
| L5 | Signing and verifying images is the cluster's matter; the chart offers digests | met | README, "Security"; deployment: "appends a digest to the tag"; a published chart has its image's digest as the default. The pipeline signs nothing and attaches no SBOM and no provenance: there is nothing for a cluster to verify but the digest |
| L6 | The chart is mapped to a catalogue of security measures | n.a. | Which catalogue applies is a matter of the deployment, not of a test tool's chart |
