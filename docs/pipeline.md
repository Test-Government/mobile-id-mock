# The pipeline

From a pull request to an image somebody rolls out. The aim: a dependency update passes through
all of it without a person, the checks are what decides, and green means it is safe to roll out
in a cluster.

**None of it has run.** Every workflow and every script that needs Docker, a registry, GitHub's
API or SK's DEMO was written and linted in a place that has none of them. [The end of this
page](#what-this-pipeline-has-not-done-even-once) lists what that covers. And **publishing is
closed**: the pipeline is complete and publishes nothing ([below](#publishing-is-closed)).

## The parts

| When | What runs | Where it is written |
|---|---|---|
| A pull request | the checks `ci / ci` and `e2e / ci` | `.github/workflows/ci.yml`, `e2e.yml`; `scripts/ci.sh`, `scripts/e2e.sh` |
| A push to `main` (a merge) | `ci` and `e2e` again, then `candidate` | `.github/workflows/publish.yml`; `scripts/publish.sh` |
| A tag `vx.y.z`, made by an owner | `release` | the same |
| Tuesdays, or when a person starts it | the DEMO check | `.github/workflows/demo-drift.yml`; `scripts/demo-drift.sh` |

A workflow step is one line that calls a script. The scripts run on a laptop with the tools of
`devbox.json`, as far as the laptop has what they need.

## What each check proves

**`devbox run ci`** needs no Docker, no cluster, no credential, and calls neither DEMO nor
GitHub.

| Step | Proves |
|---|---|
| gitleaks, shellcheck, hadolint, actionlint, zizmor, renovate-config-validator | no committed secret; the scripts, the Dockerfile, the workflows and `renovate.json` are well formed; actions are pinned by commit and no job has a wider token than it says |
| `scripts/image-scan.sh --check` | every accepted finding of the image scan has a reason and a date that has not passed |
| `scripts/drift-test.sh`, `scripts/publish-test.sh` | the DEMO gate refuses what it should, against made-up verdicts; the versions are formed as documented; publishing is closed while the switch is off |
| `scripts/chart.sh` | the chart renders valid objects for two Kubernetes versions in four shapes, refuses what it must, agrees with the mock on version, user, settings and stop timeout, and a published package runs the image it was built with |
| `./gradlew build` | the mock compiles and its tests pass, among them the three of "the mock is never wrong": SK's own client accepts it, its answers are the answers DEMO gave (the fixtures), and the test certificates have the profile of DEMO's |

**`devbox run e2e`** needs Docker. It builds the image from the `Dockerfile`, scans it (a High
or Critical finding with a published fix fails), and installs the chart on a kind cluster next to
the test PKI, in a namespace that enforces the Pod Security "restricted" profile. It proves that
the image starts as the chart runs it (not root, read-only root file system), that `helm test`
passes, that the mock answers from outside the pod (health, version, one flow per failure
account, request validation), that an upgrade and a rollback work, and that the mock stays up
and says so when the PKI is gone. With `OK_FLOW=1` it also proves an `OK` flow and the
certificate behind it: the chain, OCSP, the profile.

**The DEMO check** proves that SK's DEMO service still answers the core cases as the fixtures
say: API, certificates and signatures. The build proves the mock against the fixtures; this
proves the fixtures against DEMO. It is the only part that calls DEMO.

## The DEMO check

`demo-drift.yml` runs `./gradlew demoSync` once a week: the core cases, at most 20 requests, one
at a time, one run at a time, no retry. Each run ends in a verdict:

| Verdict | Means | What follows |
|---|---|---|
| `match` | every answer is the fixture's | publishing may go on for these fixtures, for 8 days |
| `drift` | an answer differs, or a signature does not verify | the issue labelled `sk-drift` is opened with the report, or the report is added to the open one. Publishing is closed |
| `no-verdict` | DEMO did not answer, or answered 5xx | nothing. No issue, no red run. The last `match` goes on ageing |

The run is green for all three: a DEMO that changed is not a defect of `main`, and it must not
be read as one. It is red only when the probe itself broke.

The verdict is a file, `verdict.json`: the verdict, the time, the commit, the git tree of
`src/test/resources/demo`, DEMO's version line. The run uploads it as the artifact
`demo-verdict`. An artifact, because writing one needs no permission at all: the job that calls
DEMO has a read-only token. Keeping the verdict on a branch would have given that job the right
to write the repository. Reading it back needs `actions: read`. A second job, the only one with
`issues: write`, runs the script that writes the issue.

**The gate** (`scripts/drift-gate.sh`) runs before anything is published. It passes when:

1. the newest verdict is a `match`. Only runs of `demo-drift.yml` on `main`, started by the
   schedule or by a person, are looked at, so a verdict uploaded from a branch or a pull request
   counts for nothing; runs without a verdict are passed over;
2. it is at most 8 days old;
3. it is about the same fixtures: the tree hash in the verdict is that of the commit at hand;
4. no `sk-drift` issue is open.

Anything else is a refusal with the reason, also what the gate cannot find out. So: after a
harvest nothing publishes until a run has proved the new fixtures (a person can start one); a
week without an answer from DEMO closes publishing on the ninth day; a schedule that GitHub has
switched off in a quiet repository closes it too.

**One differing run is drift.** There is no "two runs in a row" rule. A second request to make
sure would have to be sent at once, which is the retry DEMO is spared, or a week later, which
only delays the news. A single differing run already takes the proof away, so it closes
publishing either way; the only question is when people hear, and the answer is: at once. What
tells a change of DEMO from one odd answer is the person who reads the report.

### When DEMO drifts

1. Read the report in the `sk-drift` issue: which case, which difference.
2. One odd answer? Start `demo-drift` by hand (Actions, "Run workflow", on `main`). If it
   matches, it says so in the issue. Close the issue: publishing opens again.
3. DEMO changed? Harvest (`./gradlew demoSync -Pmode=harvest`, a person's command), change the
   mock until the build passes with the new fixtures, merge, start `demo-drift` by hand to
   prove them, close the issue.

The issue is never closed by a workflow.

## What green entitles you to

For a commit of `main`, green means the run of `publish.yml` for that commit is green, the job
`candidate` included. Then:

- `ghcr.io/test-government/mobile-id-mock:sha-<short commit>` exists, for linux/amd64 and
  linux/arm64, and the run's summary names its digest;
- chart `x.y.z-dev.<time>.g<commit>` exists at
  `oci://ghcr.io/test-government/charts/mobile-id-mock`, and its default image is that digest;
- both can be pulled without a login;
- that commit passed `ci` and `e2e`; the pushed digest itself was installed on kind before the
  chart was pushed; the image had no High or Critical finding with a fix on that day; and DEMO
  matched the fixtures of that commit within the last 8 days.

**That is what it is safe to roll out**: `helm upgrade --install … --version <that chart
version>`, or the image by its digest. Roll it out between test runs: the mock runs as one pod
and a rollout ends every open session (the chart's README, "One pod").

What green does not say: that the mock is right where no fixture holds DEMO's answer (README,
"Known differences" and "Known gaps"); that the linux/arm64 image starts (only amd64 is run);
that the image is signed (it is not); that DEMO has not changed since the last check.

**While publishing is closed, a green run on `main` has published nothing**, and its summary
says so. Green then means that the checks passed, no more.

## How publishing is tied to the checks

A required check guards a merge, not a push. What guards the push:

- `candidate` has `needs: [ci, e2e]`. Those are jobs of the same run, so of the same commit:
  the job cannot start unless both passed for exactly what it publishes.
- It runs only for a push and only on the first attempt of a run. A re-run publishes nothing;
  the workflow cannot be started by hand.
- `release` builds nothing. It takes the image `sha-<short>` of the tagged commit, which exists
  only if `candidate` was green for it, and refuses if there is none.
- The gate runs before the registry is logged in to.
- A tag or a chart version that exists is never written again.

Tokens: the jobs that run the gate have `contents: read`. `candidate` adds `packages: write`,
`actions: read`, `issues: read`; `release` also `contents: write`, for the draft release. No
secret is configured anywhere: every job uses the token GitHub gives the run.

## A dependency update from pull request to release

Renovate (`renovate.json`) opens a pull request for an update a week after it was released
(security updates at once; SK's client at once).

1. **The pull request** runs `ci` and `e2e`: the update is compiled, driven by SK's client,
   compared with DEMO's answers, built into an image, scanned, installed on kind, upgraded and
   rolled back.
2. **Merge.** In the automerge lane GitHub merges when both required checks are green and the
   branch is up to date; Renovate rebases a branch that fell behind. In the review lane a person
   merges.
3. **The push to `main`** runs `publish.yml`: `ci`, `e2e`, the DEMO gate, and the update is a
   candidate: an image by digest and a chart that runs it. Somebody who follows `main` can roll
   it out.
4. **A release** is an owner's decision: [releasing.md](releasing.md).

| Lane | What | Who merges |
|---|---|---|
| automerge | a new digest of a pinned base image; patch updates of libraries, of the Gradle wrapper and of the Dockerfile's base images; minors of test libraries, Gradle plugins, the Gradle wrapper and the kind node image | GitHub, on green |
| review | minors of runtime libraries and base images; actions; lock file maintenance (`devbox.lock`); the test PKI | a person |
| `major` | any major update | a person |
| `sk-client` | `ee.sk.mid:mid-rest-java-client` | a person, after reading what SK changed |

Red anywhere: the pull request stays open and the dependency dashboard (an issue Renovate keeps)
shows it. Nothing is published.

**What has to be set up on GitHub first**, by an owner:

- Renovate's App installed on this repository.
- "Allow auto-merge" switched on in the repository's settings.
- `ci / ci` and `e2e / ci` as required checks in the ruleset of `main`. Without a required check
  GitHub's auto-merge merges at once, tested or not. A check can be required only after it has
  reported once.
- No required approving review, or nothing merges by itself.

**Known conflict.** A file under `.github/workflows/` is pushed by a person: the tokens agents
work with cannot write there, and whether Renovate's App can is the organisation's open
decision. `renovate.json` therefore never merges an action update by itself. If the App cannot
write workflows, it cannot even open those pull requests, and a person applies what the
dependency dashboard lists. Four actions are pinned here; the organisation's shared job, called
at `@main`, pins its own.

## What stays manual, and why

| What | Why |
|---|---|
| Merging outside the automerge lane | a person reads a runtime minor, a major, SK's client |
| The release: the version commit, the tag, the words of the release notes, publishing the draft | a release is a decision; tags are owners' |
| Pushing anything under `.github/workflows/` | whoever can write a workflow can ask for a token that publishes |
| Required checks, "Allow auto-merge", installing Renovate | repository settings, an owner's |
| Making the two packages public after the first push | a new package on ghcr.io may come out private; the publishing job fails with that message, and the next push publishes |
| Reading an `sk-drift` issue, the harvest, closing the issue | whether DEMO changed is a judgement |
| Opening publishing (`OK_FLOW`) | it needs a test PKI that can issue Mobile-ID certificates |
| Repairing a failed publish | a re-run publishes nothing by rule: a new commit, or the next version's tag |
| Raising the test PKI image | its tags cannot be ordered by a tool |

## Publishing is closed

`OK_FLOW=0` in `scripts/ok-flow.sh`. "The mock is never wrong" has three thirds: API, signing,
certificates. The test PKI cannot issue Mobile-ID certificates, so the certificate third cannot
be shown on a cluster, and nothing is published without it: `candidate` ends green having
published nothing, and a tag fails. The README says what has to become true
("Publishing is closed"). The switch is one line in one file, changed by a pull request whose
own `e2e` run then has to pass with the `OK` flows on.

## What is not in the pipeline

- **No signature, no SBOM, no provenance attestation.** A consumer pins a digest from the
  release notes and has only GitHub's word for where it came from.
- **No static analysis of the Java code** beyond the compiler's warnings.
- **No scan on a schedule**: a finding published after a release is seen at the next build.
- **No rollout that loses no request**: the mock cannot (one pod, sessions in memory).
- **The published bytes are not the bytes of the `e2e` check.** `e2e` builds its own image from
  the same commit; `candidate` builds once more and then installs what it pushed on kind. Only
  the release reuses bytes: a release is its candidate.

## What this pipeline has not done even once

Everything that is not `devbox run ci`. Until a person pushes this branch, opens the pull
request and merges it, none of the following has happened, and each first time may fail for a
reason nobody has seen:

- `devbox run e2e`: an image built from the `Dockerfile`, the Grype scan, kind, the chart
  installed, `helm test`, upgrade, rollback, the PKI stopped. The mock's graceful stop in a pod.
- The checks `ci / ci` and `e2e / ci` reporting on a pull request, and being required.
- `demo-drift.yml`: a scheduled run, DEMO answering a GitHub runner, a verdict uploaded, the
  `sk-drift` issue opened, commented, the label created.
- `scripts/drift-gate.sh` reading runs and artifacts through `gh` with the workflow's token.
- `publish.yml`: `candidate` waiting for `ci` and `e2e`; a multi-platform build; a push to
  ghcr.io; the check without a login; `e2e` on a pushed digest; a chart pushed as an OCI
  artifact; a second attempt publishing nothing.
- A release: a tag, the digest tagged again without a build, chart `x.y.z`, the draft release.
- Renovate: any run, any pull request, any automerge.
- Publishing with the switch open.

What has run, in a container without Docker: `devbox run ci` with every step named above, and
the stop of the mock on a signal sent to the jar.
