# 0007 The chart runs one pod, asks for the PKI's address and names settings as the mock does

Status: proposed 2026-11-27

## Context

`helm/mobile-id-mock` deploys the mock on Kubernetes. Three properties of the mock decide what a
chart for it can promise, and each has an obvious, wrong way out.

- **Sessions are in the memory of the process** (`session/InMemorySessionStore`). A status poll
  has to reach the process that created the session. A chart usually offers `replicaCount` and a
  rolling update.
- **Certificates come from ee-eid-test-pki at run time** ([0004](0004-certificates-from-the-test-pki.md)).
  The mock has a default for `PKI_BASE_URL`, the service name of the compose file. A chart
  usually has a default for every value.
- **The mock is configured by eight environment variables** (`config/MockConfig`). Consumers want
  an application's settings passed through as they are, not renamed key by key; a schema that
  refuses unknown keys is what catches a misspelt one.

## Decision

1. **One pod, replaced by stopping it first.** The schema refuses `replicaCount` above 1, and
   the Deployment's strategy is `Recreate`, not a value. A second pod behind the Service would
   answer some status polls with "Session does not exist"; so would the surge of a rolling
   update, for as long as two pods are ready, and less predictably. `Recreate` makes the cost
   plain: for the length of a start-up nobody answers, and every open session is gone.
2. **`pki.baseUrl` is required and has no default.** Rendering without it fails with a message
   that says what the value is. The chart does not deploy the PKI and cannot know the name of
   its Service; the mock's own default would be a guess that renders, installs and passes its
   probes, and shows only when the first `OK` flow answers 500.
3. **Settings keep the mock's names.** `config` is a map whose keys are the mock's environment
   variables (`RP_UUID`, `RP_NAME`, `COMPLETION_DELAY_MS`, `SESSION_TTL_MINUTES`); the schema
   lists them, types them and refuses any other. The three PKI settings are under `pki`, where
   the required one is. `PORT` is the chart's. Anything else goes through `extraEnv`, which is
   open, except that it may not name a variable the chart already sets.
4. **The security profile is not a value.** The pod's and the containers' security contexts are
   written in the templates; values choose the user and group id and nothing else.
5. **No resource defaults.** `resources` is empty and the install notes warn while there is no
   memory limit.
6. **The chart's version is the mock's.** `version` and `appVersion` in `Chart.yaml` equal
   `version` in `build.gradle.kts`, `-SNAPSHOT` included, and the default image tag is `v` and
   that version.

## Consequences

- A rollout without a lost request cannot be had, with any setting. The chart's README says so
  as a property of the mock. Sessions kept outside the process would lift it, and are a change
  of the mock, not of the chart.
- No PodDisruptionBudget and no autoscaling: both are about more than one pod.
- `terminationGracePeriodSeconds` stays at the cluster's usual value. The mock does not wait for
  open polls when it is stopped, so a period as long as the longest poll would only delay the
  stop.
- The chart cannot be installed with its defaults alone. `ci/default-values.yaml` therefore
  holds that one value, and the gate checks that the defaults alone are refused.
- A variable added to the mock is usable at once through `extraEnv`. Giving it a key under
  `config` is a change of the schema, and until then the gate fails: the chart sets fewer
  variables than `MockConfig` reads.
- A cluster that assigns user ids sets `security.runAsUser` and `security.runAsGroup` to `null`.
- Somebody who installs the chart without a memory limit gets a JVM that sizes its heap by the
  node. Figures need a load test that has not been made.
- A chart-only fix needs a release of the mock. Between releases the default image does not
  exist, and the install notes say so.

## Evidence

- One pod, `Recreate`, the refusal: suite `deployment`, "runs one pod and replaces it by stopping
  it first", "refuses a second replica".
- The required address: suite `deployment`, "refuses to render without pki.baseUrl and says what
  it is"; `scripts/chart.sh`, "the defaults alone are refused for want of pki.baseUrl".
- The mock's names, typed and closed: suite `deployment`, "passes config through under the
  mock's own variable names", "refuses a config key that is not a variable of the mock",
  "refuses an extraEnv entry that names a variable the chart owns".
- Chart and mock agree on the variables and their defaults, on the version and on the user:
  `scripts/chart.sh`, "the chart's environment is the mock's", "version and appVersion are the
  mock's version", "the default user is the image's".
- The mock registers nothing that runs at shutdown: `Application.main`.
- A session is unknown to a pod that did not create it, on a cluster: `scripts/e2e.sh`, "helm
  upgrade, then helm rollback", which has not run.
- The whole list the chart is held to: `helm/mobile-id-mock/CRITERIA.md`.
