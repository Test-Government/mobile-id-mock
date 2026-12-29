# The pipeline

From a pull request to an image somebody rolls out. The aim: a dependency update passes through
all of it without a person, the checks are what decides, and green means it is safe to roll out
in a cluster.

**A merge to `main` is a release**: a push to `main` that passes everything is published under
the next version, as an image and a chart in the registry and nothing in git: no git tag, no
GitHub release ([releasing.md](releasing.md)).
Releases have been made, and some paths of the pipeline have never been taken: a re-run, a
run of the DEMO check that broke, a release that a dependency update breaks.
[The end of this page](#what-this-pipeline-has-not-done-even-once) lists both.

## The parts

| When | What runs | Where it is written |
|---|---|---|
| A pull request | the checks `ci / ci` and `e2e / ci` | `.github/workflows/ci.yml`, `e2e.yml`; `scripts/ci.sh`, `scripts/e2e.sh` |
| A push to `main` (a merge) | `ci` and `e2e` again, then `release` | `.github/workflows/publish.yml`; `scripts/publish.sh` |
| Tuesdays, or when a person starts it | the DEMO check | `.github/workflows/demo-drift.yml`; `scripts/demo-drift.sh` |

A workflow step is one line that calls a script. The scripts run on a laptop with the tools of
`devbox.json`, as far as the laptop has what they need.

`ci / ci` and `e2e / ci` are the required checks of `main`, by the organisation's tofu
(`Test-Government/.github`, `tofu/github/variables.tf`, `required_checks` of this repository),
not by a click. An owner can still merge past them: that is the owners' bypass.

Every workflow that publishes or calls DEMO runs only in `Test-Government/mobile-id-mock`: a
fork has the same files, and there the jobs are skipped and the scripts refuse.

## What each check proves

**`devbox run ci`** needs no Docker, no cluster, no credential, and calls neither DEMO nor
GitHub.

| Step | Proves |
|---|---|
| gitleaks, shellcheck, hadolint, actionlint, zizmor, renovate-config-validator | no committed secret; the scripts, the Dockerfile, the workflows and `renovate.json` are well formed; actions are pinned by commit and no job has a wider token than it says |
| `awk` on `docker-compose.yml` | every port the compose file publishes is bound to loopback (`127.0.0.1`), and it publishes at least one |
| `jq` on `renovate.json` | no rule switches automerge on ([below](#switching-automerge-on)) |
| `scripts/image-scan.sh --check` | every accepted finding of the image scan has a reason and a date that has not passed |
| `scripts/drift-test.sh` | the DEMO gate refuses what it should, against made-up verdicts and made-up runs, and tells a refusal from a gate that could not work; without `--test` it fails on every one of its test inputs; the verdict is written as documented; `scripts/demo-drift.sh` calls nothing outside the scheduled workflow, in a fork or on a re-run; the `sk-drift` issue keeps its form whatever DEMO answered: the report cannot end its code block, and a value of the verdict cannot write Markdown |
| `scripts/publish-test.sh` | the version in the files is `x.y.z-SNAPSHOT` and the next release is one more than the highest number taken, counted as a number, and at least the file's, so that a hole is not filled; the switch stands at 0 or 1; publishing is closed while it is off, in a made-up repository whatever it is here; with the switch open, in a made-up repository with stand-ins for the registry and a directory as its origin: the order of a release (the image asked for without a login before a chart is pushed, the image tag last), that image and chart are given the commit that was built, that `gh` is not called and no git tag is made by any run, that a git tag in the repository takes no number, that the run's summary has the facts of the release, that a number a failed run left something under is never written, that a name the registry's list left out is found before anything is built, that a chart push the registry fails is tried three times and no more, that a private image ends the run before any chart is pushed, what a run leaves that fails at the image tag, that a refused gate ends green and a failed one red, that a re-run and every ref but `main` are refused, that nothing is decided on a registry's unclear answer, that "without a login" is an empty directory as the Docker configuration and as the place of helm's, that the job's token is in the environment of the DEMO gate alone, on the standard input of the two logins, and in no argument and no line of the output or of the summary; from the text of `scripts/publish.sh`, that no line of it calls `gh`, pushes, or makes or lists a git tag; from the text of the workflows, that `publish.yml` starts on a push to `main` only and runs one at a time, that its publishing job waits for `ci` and `e2e`, runs only here, for a push, on the first attempt and on `main`, and has exactly its four permissions, of which only `packages` writes, that no job of it can write the repository, that no job written here restores a cache and that each installs the same devbox, named by version and checksum; and, from the text of `scripts/e2e.sh`, that it calls Gradle only where it was given no package, so never beside the publishing token |
| `scripts/chart.sh` | the chart renders valid objects for two Kubernetes versions in four shapes, refuses what it must, agrees with the mock on version, user, settings and stop timeout, and a published package runs the image it was built with and names the commit it was given; the node image of the `e2e` cluster is the one of the kind in `devbox.lock` |
| `./gradlew build` | the mock compiles and its tests pass, among them the three of "the mock is never wrong": SK's own client accepts it; its answers are the answers DEMO gave (the fixtures); and the certificate profiles of DEMO are in the fixtures, with the round trip that proves the tests' own certificates have them. That round trip proves that the reader and the builder of a profile agree, and nothing about DEMO; the comparison of a certificate from the test PKI with DEMO's profile needs a PKI to ask and is skipped here: `devbox run e2e` makes it |
| `git diff --exit-code -- docs/openapi.json` | the committed OpenAPI document is the one the build writes from the annotations in the code |

**`devbox run e2e`** needs Docker. It builds the image from the `Dockerfile` for the machine's
platform, scans it (a High or Critical finding with a published fix fails), and installs the
chart on a kind cluster next to the test PKI, in a namespace that enforces the Pod Security
"restricted" profile. It first shows that the namespace does refuse (a privileged pod, asked
for with `--dry-run=server`, is turned down by that profile), so that "the chart's pods were
admitted" says something. It proves that the image starts as the chart runs it (not root,
read-only root file system), that `helm test` passes, that the mock answers from outside the pod
(health, version, one flow per failure account, request validation), that an upgrade and a
rollback work, and that the mock stays up and says so when the PKI is gone. It also proves an
`OK` flow for signing and for authentication and the certificate behind it: its chain under the
PKI's CA and root, the OCSP answer, and the profile of a PKI leaf against DEMO's. That part is
switched by `OK_FLOW` in `scripts/ok-flow.sh`, which is 1; at 0 it is left out, and nothing is
published.

What it installs is in its log ("the pod runs …"): the image it built, loaded into the node and
never pulled; or, when `scripts/publish.sh` calls it, a packaged chart with that package's own
default image, a digest the node pulls from the registry.

**The DEMO check** proves that SK's DEMO service still answers the core cases as the fixtures
say: API, certificates and signatures. The build proves the mock against the fixtures; this
proves the fixtures against DEMO. It is the only part that calls DEMO.

## The DEMO check

`demo-drift.yml` runs `./gradlew demoSync` once a week: the core cases, at most 20 requests, one
at a time, one run at a time, no retry. Each run ends in a verdict:

| Verdict | Means | What follows |
|---|---|---|
| `match` | every answer is the fixture's | publishing may go on for these fixtures and this probe, for 8 days |
| `drift` | an answer differs, or a signature does not verify | the issue labelled `sk-drift` is opened with the report, or the report is added to the open one. Publishing is closed |
| `no-verdict` | DEMO was not reached: no answer, a 5xx, or the first request answered by something in front of it | nothing. No issue, no red run. The last `match` goes on ageing |
| `broken` | the probe itself did not work: it threw, or left no result | the run is red. Publishing is closed until a run works again |

The run is green for the first three: a DEMO that changed is not a defect of `main`, and it must
not be read as one. It is red only when the probe itself broke.

**When DEMO was not reached.** The first request of a run is the version line. If the answer to
it is 403, 429, a redirect or an HTML page, something in front of DEMO answered (a filter, a
rate limit, a maintenance page), and the run ends there without a verdict and without a second
request. After the first answer of the service itself, every answer is compared with its
fixture, a 403 included: one refused case is drift and opens the issue. The rule cannot hide a
drift as a match. It can hide one as `no-verdict`, if DEMO itself begins to answer its version
line that way, and then the last `match` ages and closes publishing on the ninth day.

**The verdict is a file**, `verdict.json`: the verdict, the time, the commit, DEMO's version
line, and two git trees of that commit: the fixtures (`src/test/resources/demo`) and the probe's
own code (`src/test/groovy/ee/testgov/mobileidmock/demo`: the list of cases, the comparison, the
reduction to placeholders). The run uploads it as the artifact `demo-verdict`. An artifact,
because writing one needs no permission at all: the job that calls DEMO has a read-only token.
Keeping the verdict on a branch would have given that job the right to write the repository.
Reading it back needs `actions: read`. A second job, the only one with `issues: write`, runs
the script that writes the issue.

**Who can start it.** The schedule, and anyone who can write to the repository ("Run workflow",
on `main`). Each start by hand is a person's decision, and nothing here limits how often it is
taken: that is the limit of this control. What is held: the workflow runs only in this
repository and only on `main`; `scripts/demo-drift.sh` refuses every attempt of a run but the
first, so "Re-run jobs" calls nothing; and the probe refuses on a CI machine unless that script
started it (`demo/DemoGuard`), so a build job that names the task calls nothing. A pull request
could remove any of these. The review of the pull request is what holds that.

**The gate** (`scripts/drift-gate.sh`) runs before anything is published. It reads the runs of
`demo-drift.yml`, newest first, and counts only those on `main`, started by the schedule or by a
person, whose commit is a commit of `main` (a run started on a tag called `main`, or from a pull
request, counts for nothing). It passes when all six of these hold, the six in the
script's header:

1. there is a newest verdict: a run whose verdict is `no-verdict` is passed over, and the first
   run that is anything else decides;
2. that run ended well, on its first attempt, and left a verdict file that can be read, about
   the commit it ran from. A run that failed or was cancelled, a re-run, a run without the
   file, a file that cannot be read and a verdict `broken` are not passed over: the probe did
   not work, and no older `match` counts until a run works again;
3. that verdict is a `match`;
4. it is at most 8 days old;
5. it is about what the commit at hand has: the same tree of the fixtures and the same tree of
   the probe's code;
6. no `sk-drift` issue is open.

The gate asks GitHub, git and the clock, and takes none of the six from its environment. Its
tests give it made-up runs and verdicts through variables named `DRIFT_…`, which it reads only
when called with `--test`; `scripts/publish.sh` calls it without, and a live call that finds
such a variable set fails instead of passing.

A gate that does not pass ends in one of two ways, and `scripts/publish.sh` treats them
differently:

| | Means | The job `release` |
|---|---|---|
| **refused** | the gate worked and one of the six does not hold | green, and the summary says "Nothing was published: the DEMO gate refused" with the reason |
| **failed** | the gate could not work: GitHub did not answer, no token, no `origin/main`, a test input in the environment | red |

So a drift, a stale match or a probe that broke does not turn `main` red on every push: the
commit is not at fault. Nothing is published either way, and the commit is not released later
by itself: the next push to `main` that passes the gate releases `main` as it is then.

What follows from the rules: after a harvest nothing publishes until a run has proved the new
fixtures, and after a change under `demo/` in the tests nothing publishes until a run has been
made with the new code (a person can start one, or the next Tuesday does); a week without an
answer from DEMO closes publishing on the ninth day; a schedule that GitHub has switched off in
a quiet repository closes it too; a cancelled or re-run `demo-drift` run closes it until the
next run.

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

## What a release is, step by step

`release` runs `scripts/publish.sh release` after `ci` and `e2e` of the same run passed. A
step that fails ends the job, and what stands behind it has not happened:

1. the switch, the event (this repository, a push, first attempt, `main`), the DEMO gate;
2. **the version**: `x.y.n` with `x.y` from the file's `x.y.z-SNAPSHOT` and `n` one more than
   the highest patch number that an image tag `vx.y.n` or a chart `x.y.n` has, and at least
   `z` ([releasing.md](releasing.md#the-version)). The tags of the image and the versions of
   the chart are listed from the registry (`crane ls`); the repository's tags are not asked
   for. A package that does not exist yet has no tags, and only the registry's "there is no
   such repository" says so: any other failure of a list ends the job. The two names of the
   number chosen are then asked for one by one, and the job ends if one exists;
3. the image is built once, for linux/amd64 and linux/arm64, and pushed **by digest, without a
   tag**;
4. the image is fetched by its digest **without a login**. A private image package ends the
   job here, before a chart exists: a chart that anybody can list is not to run an image that
   only a login can pull. Nothing carries the number yet, and the next push takes it again;
5. each of the two platforms of that digest is scanned;
6. the chart `x.y.n` is packaged, with image `vx.y.n` at that digest as its default and the
   commit as the annotation `org.opencontainers.image.revision` of its `Chart.yaml`, and that
   file is installed on kind by `scripts/e2e.sh`. The node pulls the digest from the registry
   (a reference with a digest is resolved by the digest, so the tag need not exist yet), with
   the job's own login, so that the install does not depend on whether the package is public
   yet. **Gradle does not run in this step**, nor anywhere else in this job outside the image's
   build container: the job holds the token that writes the packages,
   and Gradle would run its wrapper's jar, every plugin and every test dependency beside it.
   The one part of `scripts/e2e.sh` that needs Gradle, the comparison of a PKI leaf's profile
   with DEMO's, is left out when the script is given a package: it reads the PKI and the
   fixtures, not the chart or the image, and the `e2e` job of the same run, whose token only
   reads, has made it for this commit;
7. the same file is pushed as the chart; a push the registry fails is made again, three times
   at most;
8. the chart is fetched **without a login**. A private chart package ends the job here: the
   chart stays, and its number is used up;
9. the digest gets the tag `vx.y.n`, and the registry is asked for it. This is the release;
10. the run's summary says "Released `vx.y.n`" and has the facts as a table: the image with
    its digest, the chart, the commit, DEMO's version line.

Nothing is written to the repository: no git tag, no GitHub release, and no call of GitHub's
API but the DEMO gate's questions. The image tag is what says "version `x.y.n` is a release",
and it is written only when image and chart exist under that version and can be pulled. Which
commit a version is, the image and the chart say themselves
([releasing.md](releasing.md#from-a-version-to-its-commit)). A job that fails on the way
leaves, depending on how far it got, an untagged digest or a chart `x.y.n` without its image
tag. None of it is written again: the next run takes a number above every chart and image tag
there is. A chart without its image tag is no release, but it is visible: whatever lists the
registry sees the chart of a failed run, and Helm without `--version` and Renovate take the
highest version they find. The image such a chart runs is the digest that was scanned and
installed, and it can be pulled; what it lacks is the tag
([releasing.md](releasing.md#when-a-release-fails) has every case).

One run at a time: the workflow has one concurrency group and does not cancel a run in
progress, so two merges never choose a version at once. GitHub keeps one run waiting behind the
one in progress. A waiting run that a newer push supersedes is cancelled by GitHub; its commit
is released as part of the newer one, under one version. A re-run joins the group like a new
run: the re-run of an older run can take the place of a waiting run, whose commit is then
released only with the next push, because the re-run itself publishes nothing. So a `publish`
run is not re-run while another one waits.

A job that fails before `scripts/publish.sh` starts, while it installs its tools, has done none
of these steps, and no number is used. A re-run does not release the commit: the condition of
the job in `publish.yml` holds only for the first attempt of a run, so a later attempt skips the
job, and the script fails on any attempt but the first before it asks the gate or the registry.
The next push to `main` is what releases. This has happened once: the download of the devbox
CLI's release archive failed.

## What green entitles you to

For a commit of `main`, green means the run of `publish.yml` for that commit is green, the job
`release` included, **and its summary says "Released `vx.y.z`"**. Then:

- `ghcr.io/test-government/mobile-id-mock:vx.y.z` exists, for linux/amd64 and linux/arm64, and
  the run's summary names its digest;
- chart `x.y.z` exists at `oci://ghcr.io/test-government/charts/mobile-id-mock`, and its
  default image is that tag at that digest;
- both can be pulled without a login, and both name that commit
  (`org.opencontainers.image.revision`: the image's label, the chart's annotation);
- that commit passed `ci` and `e2e`; the pushed digest itself was installed on kind, from the
  chart file that was then pushed; neither platform of the image had a High or Critical finding
  with a fix on that day; and DEMO matched the fixtures of that commit, compared by the probe of
  that commit, within the last 8 days.

**That is what it is safe to roll out**: `helm upgrade --install … --version x.y.z`, or the
image by its digest. Roll it out between test runs: the mock runs as one pod and a rollout ends
every open session (the chart's README, "One pod").

**A green run whose summary says "Nothing was published"** has published nothing: publishing is
closed by the switch, or the DEMO gate refused. Green then means that the checks passed, no
more, and the commit has no version of its own.

What green does not say: that the mock is right where no fixture holds DEMO's answer (README,
"Known differences" and "Known gaps"); that the linux/arm64 image starts (only amd64 is run);
that the image is signed (it is not); that DEMO has not changed since the last check; that the
change is only a patch because its number is one (a person decides that, in the pull request).

## How publishing is tied to the checks

A required check guards a merge, not a push. What guards the push:

- `release` has `needs: [ci, e2e]`. Those are jobs of the same run, so of the same commit:
  the job cannot start unless both passed for exactly what it publishes.
- It runs only in this repository, only for a push and only on the first attempt of a run. A
  re-run publishes nothing; the workflow cannot be started by hand, and no tag starts it: a
  push to `main` is its only trigger.
- The gate runs before the registry is logged in to.
- The image tag comes last, after image and chart exist and can be pulled.
- The image is fetched without a login before the chart is pushed, the chart after its push.
- An image tag or a chart version that exists is never written again: a release's
  number is above every one that exists, and each name is asked for once more before the
  build. "Exists" is asked strictly: only the registry's answer "there is no such manifest"
  counts as absent, and only "there is no such repository" as a package without tags. A
  registry that does not answer, or answers anything else, ends the job.

Tokens: every job has `contents: read`, so no job of this workflow can write the repository:
not a branch, not a tag, not a release. `release` has `packages: write`, `actions: read` and
`issues: read` besides. No secret is configured anywhere: every job uses the token GitHub
gives the run. `scripts/publish.sh` takes that token out of its environment as its first act
and hands it only to the DEMO gate, to the two registry logins and the kind node's pull
secret: the build, the scan, helm, crane, git and kind do not inherit it. They can still read
the registry login the job made, which is what they push and pull with.

Tags: only the organisation's owners can create one in this repository, and no workflow here
starts on one. An account that can write cannot publish by pushing a tag, onto whichever
commit of the repository and whatever that commit's workflow file says, and cannot take the
name of a version in git: a version has no name there.

Caches: the jobs written here, which are the one that publishes and the two of the DEMO check,
restore none, neither the Nix store nor the devbox CLI. A cache of the repository is written by
other jobs, among them the gate's own, which runs whatever was merged; a job that publishes,
asks DEMO or writes the issue installs its tools afresh. The gate's jobs (`ci`, `e2e`) are the
organisation's shared job and do use the cache; their token only reads.

**What these controls do not hold.** An account that can write to the repository can push a
branch with a workflow of its own that asks for `packages: write`, and publish from it whatever
it likes under this repository's packages, past every script here. The same account can start
the DEMO check. Nothing in this repository can prevent either: what holds is who has write
access, and that a file under `.github/workflows/` reaches `main` only through a reviewed pull
request. The gate's own protection against a made-up verdict (only runs of `main`, by commit)
is against a mistake and against a pull request from a fork, not against such an account.

## A dependency update from pull request to release

Renovate (`renovate.json`) opens a pull request for an update a week after it was released
(security updates at once; SK's client at once). **Nobody reads it before it merges**, and
every update is treated so, majors included: the mock is meant to keep itself up to date
without anybody being there, and an update that waits for a reader waits for as long as nobody
looks (the organisation's `docs/adr/0003-renovate-merges-on-green.md`).

1. **The pull request** runs `ci` and `e2e`: the update is compiled, driven by SK's client,
   compared with DEMO's answers, built into an image, scanned, installed on kind, upgraded and
   rolled back. Both are required checks of `main`.
2. **The approval.** `main` requires one, and an author cannot give it. The organisation's
   App `test-government-reviewer` gives it, in a job that follows Renovate in the same run of
   the organisation's `renovate.yml`: to an open pull request whose author is Renovate's App
   and whose branch is `renovate/*`. It reads nothing: the approval says who proposed the
   change, not that it is good. No workflow of this repository has a part in it.
3. **The merge.** Renovate asks GitHub for auto-merge on every pull request it opens
   (`"automerge": true`), and GitHub merges once the approval is there, both checks are green
   and the branch has `main` in it: two updates that are each green can be wrong together, so
   each is checked on top of what merged before it. After a merge the other open pull requests
   are behind. Renovate's next run rebuilds them (`"rebaseWhen": "behind-base-branch"`), each
   is approved again by the same run and checked again, and the first to turn green merges:
   one update merges per run. The run is scheduled every hour, and GitHub starts a scheduled
   run when it has the room: of this one, two in its first seventeen hours. So a few updates
   merge a day, each as a release of its own, and a batch that opens together takes days.
   Until a run comes, or an owner starts one by hand, the others wait approved and green.
4. **The push to `main`** runs `publish.yml`: `ci`, `e2e`, the DEMO gate, and the update is a
   release: the next patch version, as image and chart ([releasing.md](releasing.md)). A merged
   update is a published version; nothing stands between the merge and it but the checks.
   Should a merge arrive while the release of the one before is still running, it waits, and a
   third takes the waiting one's place: the last run releases `main` with all of them in it.

Red anywhere: the pull request stays open and nothing is published. Nothing tells anybody.
Ten can be open at once; one that stays red keeps its place among them. There is no dependency
dashboard (`dependencyDashboard` is off in `renovate.json`): the open pull requests with the
label `dependencies` are the list.

A branch `renovate/*` is Renovate's alone. A ruleset of the organisation lets only its App
and an owner push there: the approval is given to whatever such a branch holds, so nothing
else may be able to put a commit on one.

Some updates come together, because a merged pull request is a release and because they are
only right as a set: the test libraries (Groovy, Spock, rest-assured, commons-codec, Bouncy
Castle) in one pull request for minors and patches and one for majors; the patches of the
runtime libraries in one; Javalin with its OpenAPI plugins in one; all actions in one. SK's
client, a runtime minor, the Gradle wrapper, BuildKit and the devbox CLI each come alone.

To keep an update from merging by itself, a rule in `renovate.json` sets `"automerge": false`
for it and says why in its description (`devbox run ci` fails for one that does not say); to
keep it from being proposed at all, the rule holds the version back (`allowedVersions`) or
switches the update off. Closing the pull request does neither: the next version opens another.

### What the checks of a pull request do not try

An update that merges green and is wrong all the same shows on `main`, in the run that would
have published it. Three kinds are known:

- **Actions of `publish.yml` and `demo-drift.yml`.** Those workflows do not run for a pull
  request. A bumped action there runs first in the release of its own merge, or in the next
  scheduled DEMO check.
- **The BuildKit image of `scripts/publish.sh`**, raised by version and digest. It builds only
  in `release`; the merge is the first build with it.
- **A base image or a library whose fault the tests do not reach.** The scan and the `OK`
  flows are what there is.

A release that fails publishes nothing, and a re-run publishes nothing by rule: `main` stays
unreleased until the next push that passes. The fix is a pull request (a revert, or the
adaptation), which is a person's or an agent's to open.

The devbox CLI of those workflows used to be a fourth kind and is not: it is named by version
and by the SHA-256 of its binary (`devbox-version`, `sha256-checksum`), Renovate raises the
version and then runs `scripts/devbox-cli.sh write`, which downloads that version's archive
and writes the checksum beside every version, and `devbox run ci` runs the same script as a
check. A pull request with a version and another version's checksum is red.

### What Renovate does not propose

- The organisation's shared job is called at `@main` and is not pinned, by the organisation's
  decision: a rule in `renovate.json` keeps the pinning preset from proposing a commit for it.
- The node image of the `e2e` cluster belongs to the kind release in `devbox.lock`: whoever
  raises kind takes the image that kind's release notes name, and `devbox run ci` fails until
  `e2e/kind-cluster.yaml` says the same version.
- A newer test PKI: its tags are `sha-<commit>`, which no tool can order.
- A newer line of the JDK image than the one the `Dockerfile` names.

### After the merge

What a reader would have done before the merge is done afterwards, by the lab's `/maintain`
pass over this repository (`test-government-lab`, `.claude/skills/maintain/SKILL.md`). It
lists the merged pull requests of Renovate's that do not carry the label `read`, and for each
reads what the update's own release notes say changed. Then it writes on the pull request what
the reading came to, as a comment, and puts the label: which updates have been read is on
GitHub, the same for everybody who runs a pass, and a pull request without the label is one
nobody has read. The other labels sort them: `major`, `sk-client`, `security`, `test-pki`.
What it looks for:

- a change of behaviour that a consumer of the mock meets: then the minor or the major version
  is raised now, in a pull request of its own
  ([releasing.md](releasing.md#raising-the-minor-or-the-major-version)). A major update of a
  dependency was published as a patch of the mock, and this is where that is put right;
- a deprecation or a migration the update asks for and the code has not made;
- a new SK client: what SK changed in the service, and whether the fixtures still say it;
- a release that failed on `main` because of an update, and a pull request that has stayed red.

Nothing runs that pass on a schedule. Until someone starts it, an update is published unread.

### What has to exist on GitHub's side

All of it is the organisation's (`Test-Government/.github`), by pull request and an owner's
`tofu apply`, never by clicks:

- Renovate's App installed on this repository;
- `ci / ci` and `e2e / ci` required, `allow_auto_merge`, and `renovate_automerge` for this
  repository in `tofu/github`: the last brings the ruleset on `renovate/*`, without which the
  approving job approves nothing here;
- the App `test-government-reviewer` installed on this repository;
- in its `renovate.yml`, the one command Renovate may run here: `sh scripts/devbox-cli.sh write`.

Where one is missing, nothing merges unread, and nothing breaks: without the reviewer App or
the ruleset the approving job says so and ends green, without the approval GitHub does not
merge, and without the allowed command a devbox update is a red pull request.

**Actions.** A file under `.github/workflows/` is pushed by a person: the tokens agents work
with cannot write there. Renovate's App can (`workflows` in the organisation's
`github-apps.json`), so it opens the pull request of a bumped action, and that pull request
merges as the others do. Four actions are pinned here; the organisation's shared jobs pin
their own.

## What stays manual, and why

| What | Why |
|---|---|
| Merging a pull request that is not Renovate's | a merge is a release, and `main` requires an approval the author cannot give. Renovate's merge by themselves ([above](#a-dependency-update-from-pull-request-to-release)) |
| Reading a dependency update | nobody does before the merge; the lab's `/maintain` pass does afterwards, when someone starts it ([above](#after-the-merge)) |
| Taking up a pull request of Renovate's that stays red, or a release that an update broke | nothing reminds anybody; the same pass finds them |
| Raising the minor or the major version: `x.y.0-SNAPSHOT` in `build.gradle.kts` and `Chart.yaml` | the workflow counts patches; what a change promises a consumer is a judgement ([releasing.md](releasing.md#raising-the-minor-or-the-major-version)) |
| Pushing anything under `.github/workflows/` | whoever can write a workflow can ask for a token that publishes |
| Required checks, auto-merge, the reviewer's secrets, the ruleset on `renovate/*` | the organisation's tofu, applied by an owner ([above](#what-has-to-exist-on-githubs-side)) |
| Installing Renovate's App and the reviewer App | an owner's |
| Making the two packages public after the first push | a new package on ghcr.io may come out private. `release` fails with a message that names it: for the image before a chart is pushed, for the chart after its push and before any tag. An owner makes the package public (its settings), and the next push releases: under the same number after the image, under the next after the chart. Two packages that both come out private are two failed runs |
| Reading an `sk-drift` issue, the harvest, closing the issue | whether DEMO changed is a judgement |
| Starting the DEMO check by hand | after a harvest or a change of the probe, a person decides to ask DEMO |
| Closing publishing, or opening it again (`OK_FLOW`) | a pull request, whose own `e2e` run has to pass with the line it changes |
| Repairing a failed publish | a re-run publishes nothing by rule, also when the job failed before the script started: the next push to `main` releases, under a number above everything the failed run left. A run is not re-run while another waits: the re-run can take the waiting run's place |
| Finding the commit of a version, and what changed since another | no tag and no release notes say it: the image's label and the chart's annotation name the commit, and the history between two commits is the change ([releasing.md](releasing.md#from-a-version-to-its-commit)) |
| Raising the test PKI (the chart version in `scripts/e2e.sh`, the image in `docker-compose.yml`) | the two change together, and the image's tags cannot be ordered by a tool |
| Raising kind and its node image | the two change together, by a person, in one pull request |

## What stands before a release

`OK_FLOW=1` in `scripts/ok-flow.sh`: the switch is open. "The mock is never wrong" has three
thirds: API, signing, certificates. The certificate third is shown on a cluster, by the `OK`
flows of `scripts/e2e.sh` with certificates of a test PKI that issues Mobile-ID certificates,
and nothing is published without it: while the switch is 0, `release` ends green having
published nothing. The switch is one line in one file, changed by a pull request whose own
`e2e` run then has to pass.

The README lists what a push to `main` needs to become a release
("What stands before a release"): the test PKI pinned for `e2e` with the Mobile-ID issuer, a
`match` of the DEMO check that is fresh and about the commit's fixtures and probe, and both
packages public.

## What is not in the pipeline

- **No signature, no SBOM, no provenance attestation.** A consumer pins a digest from the
  registry or the run's summary and has only GitHub's word for where it came from. The commit
  an image or a chart names is what the publishing job wrote into it, and nothing proves it.
- **No static analysis of the Java code** beyond the compiler's warnings.
- **No scan on a schedule**: a finding published after a release is seen at the next build.
- **No rollout that loses no request**: the mock cannot (one pod, sessions in memory).
- **The published bytes are not the bytes of the `e2e` check.** `e2e` builds its own image from
  the same commit, for one platform; `release` builds once more, for two, and then installs
  what it pushed on kind.
- **The `e2e` check of a pull request scans one platform**, the runner's. Both are scanned
  before a release gets its tag.
- **No git tag, no GitHub release, no release notes.** A version is in the registry only. The
  repository's page lists no versions, `git describe` knows none, and nothing says in words
  what changed between two of them: that is the history between their commits. The run's
  summary is the one record on GitHub's side, and GitHub keeps a run for a limited time.

## What this pipeline has not done even once

None of the following has happened, and each first time may fail for a reason nobody has seen.
In the order in which it will first happen:

- In `devbox run e2e`: the mock's graceful stop in a pod.
- Renovate: a pull request of the lock file maintenance; the ruleset refusing a push to
  `renovate/*`; a release that an update breaks.
- The reading after the merge: of an update that changes what the code uses, or what a
  consumer of the mock meets.
- `demo-drift.yml`: a verdict uploaded from a run that broke; a `match` told in an open
  `sk-drift` issue; what DEMO's first answer looks like when it does not answer a GitHub
  runner.
- `scripts/drift-gate.sh`: a refusal for any reason but "no run has left a verdict" and a
  newest verdict of `drift`: not for a verdict that is too old, for other fixtures or another
  probe, or for an open issue beside a `match`.
- In a release: what ghcr.io answers for a package that does not exist yet; a number chosen
  above what a failed run left; a waiting run superseded, and a re-run joining the group.
- The organisation's ruleset refusing a tag pushed by an account that is no owner.
- `publish.yml`: a second attempt publishing nothing; the check without a login for a package
  that came out private.

What has run:

- Renovate, as the organisation's App: pull requests opened and rebuilt on branches
  `renovate/*` under the ruleset that keeps those branches its own, each with auto-merge asked
  for; `scripts/devbox-cli.sh write` run on its branch, so that the pull request of a new
  devbox CLI has the checksum beside the version and `ci / ci` is green on it; a Gradle
  wrapper raised with its checksum, jar and scripts, green as well; a major update of the
  test libraries, red, as `renovate.json` says it will be.
- An update from pull request to release with nobody acting: eight pull requests approved by
  the reviewer App in the run that built their branches; the first to turn green, a new
  BuildKit for `scripts/publish.sh`, merged by GitHub's auto-merge, and the release of that
  merge, `v0.1.5`, was the first build with that BuildKit. It went in as a squash: one commit
  on `main`, with the pull request's number in its subject.
- The reading after the merge, of that update: the comment and the label `read` on its pull
  request.
- The reading of the red one: the major update of the test libraries needed Groovy 6 with its
  Spock, and rest-assured 7 with the modules it no longer brings along. That went in as a pull
  request of its own, merged by a person, and the red pull request has a comment that names
  it and no label.
- The required checks holding back a pull request that had its approval and auto-merge: the
  red one stayed open until Renovate closed it, the adaptation having raised the same
  libraries.
- Updates merging on the schedule alone: a scheduled run of Renovate rebuilt the branches
  that were behind, the reviewer App approved each a second time, the first to turn green
  merged and was released, and the next scheduled run did the same for the next. Before the
  first of those runs came, six updates waited approved and green for more than four hours.
- The reading of those: each merged update has its comment and the label `read`.
- A release waiting behind the one before it, and then made.
- A `publish` run red before it published anything, for a reason that was not the change:
  Maven Central answered `429` to the build. Nothing was published by that run, and the
  release of the next merge held its change as well.
- `devbox run ci` with every step named above, in a container without Docker and as the check
  `ci / ci`, and with it the stop of the mock on a signal sent to the jar.
- `devbox run e2e` as the check `e2e / ci`, on a GitHub runner, with its `OK` flows: an image
  built from the `Dockerfile`, the Grype scan of one platform, kind with the pinned node image,
  the test PKI from its own chart, the namespace refusing a privileged pod, the chart
  installed, `helm test`, the failure accounts, request validation, the `OK` flows (the chain
  verified and the OCSP answer verified and `good`, by `openssl`, which the run installed from
  `devbox.json`, and the run of `CertificateProfileSpec` against the PKI), upgrade, rollback,
  the PKI stopped.
- `publish.yml` on a push to `main`: `ci` and `e2e` as its own jobs, and the publishing job
  waiting for both, with devbox installed by version and checksum, without a cache.
- The publishing job refused by the gate, once: `scripts/drift-gate.sh` asking GitHub with the
  job's token, at a time when `demo-drift.yml` had no run. It refused ("no run of
  demo-drift.yml on main has left a verdict"), the summary said "Nothing was published", and
  the job ended green. On another push the job failed before the script: the download of the
  devbox CLI's release archive failed.
- The publishing job behind the gate, on several pushes to `main`, for builds named by their
  commit (image `sha-<commit>`, chart `0.1.0-dev.…`; none is a release): the gate passing on a
  verdict read from GitHub; the registry asked for names that do not exist; a builder started
  from the pinned BuildKit image; a two-platform build pushed by digest without a tag; Grype
  scanning each platform from the registry; the packaged chart installed on kind, the node
  pulling the digest with the job's login; that chart pushed as an OCI artifact, and one push
  that ghcr.io failed, which ended that run; image and chart fetched without a login;
  `crane tag` on the digest.
- A release, as `v0.1.0` and `v0.1.1`: the gate passing on a fresh `match`; the tags of the
  two packages listed and the number chosen as one above the highest; the two-platform digest
  scanned on each platform; chart `x.y.z` packaged with that digest and the commit, installed
  on kind by the digest, pushed, and fetched without a login; the tag `vx.y.z` put on the
  digest last. Of what was published, `crane config` of the image shows the label of the
  commit and `helm show chart` of the chart its annotation.
- The gate refusing for a newest verdict of `drift`, on three pushes to `main`: each run ended
  green with "Nothing was published", and the first push after the next `match` released
  `main` as it was then, those three included.
- `demo-drift.yml` on its schedule: a `match`; a `drift` in one case, and with it the issue
  opened with the label `sk-drift`; the next week's run, a `drift` again, commenting on that
  issue.
- `demo-drift.yml` started by hand on `main`: devbox installed by version and checksum
  in both jobs, DEMO answering a GitHub runner (10 cases, 14 requests), the verdict `match`
  uploaded as the artifact `demo-verdict` and downloaded by the second job, where
  `scripts/drift-issue.sh` found nothing to tell.
