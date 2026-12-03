# 0011 A push to main that passes is a release: a version in the registry, and nothing in git

Status: proposed 2026-12-03

Replaces points 1, 2, 3, 8 and 9 of [0009](0009-candidates-from-main-releases-by-tag.md), and
what its point 14 says about a tag. Each part names what an owner might choose instead.

## Context

In the organisation only owners create a tag, unless a repository's entry in its tofu opens
tag creation to everybody who can write (`workflow_creates_tags`). Where an owner's tag
publishes, a merged change reaches a consumer in two forms: at once as a build named by its
commit, which nobody can order or read a change from, and later as a version, when an owner
has made two pull requests and a tag. A consumer that wants versions waits for a person; a
consumer that does not wait pins names that say nothing.

What decides whether a commit of `main` may be rolled out is the same in both forms: the two
checks, the DEMO gate, the scan, the install on kind. A tag adds a person's decision to that,
and no check.

A version has to be found by the workflow then, and two things stand against the simple answer
"the last one plus one": a run can fail after it has pushed something, and two merges can
follow each other within minutes.

A workflow's token cannot create a tag while tag creation is an owner's. Opening it for the
workflow opens it for every account that can write, because a ruleset cannot tell the two
apart.

## Decision

1. **Every push to `main` that passes is a release.** The publishing job, after `ci` and `e2e`
   of the same run and the DEMO gate, publishes image `vx.y.z` and chart `x.y.z`. There is no
   build of `main` that is not a release, and no tag starts anything. *Instead:* an owner's
   tag releases a build that `main` published before (0009, point 1): a person decides each
   release, and consumers of `main` pin commits.
2. **The files say `x.y.z-SNAPSHOT`, always, and the workflow finds the number.** `x.y` and the
   lowest `z` are the file's (`build.gradle.kts`, `Chart.yaml`, held equal by the gate). A
   release is `x.y.n` with `n` one more than the highest patch number that exists in `x.y`,
   and at least `z`. A person raises the minor or the
   major version by a pull request that sets the file, for example to `0.2.0-SNAPSHOT`: that
   merge is release `0.2.0`. *Instead:* derive the step from the commit subjects
   (`feat:` a minor, `fix:` a patch, `!` a major). Then a subject decides what a consumer is
   promised, a wrong one cannot be taken back once it is published, and Renovate's subjects
   would have to be made to fit. *Or:* a commit by the workflow that raises the file after
   each release, which is a push to `main` by a token, past the pull request the ruleset asks
   for.
3. **"Exists" is asked of the registry, and the highest counts**: the image tags `vx.y.n` and
   the chart versions `x.y.n` are listed, and the release is one above the highest of them
   all. The repository is not asked: a git tag takes no number. The registry is asked
   strictly: only "there is no such repository" is a package without tags, only "there is no
   such manifest" a name that is free. A run that failed after it pushed a chart has used
   its number up; the next push takes the next one. Nothing is written twice, a release is
   never lower than one that exists, and a gap in the numbers is what a failed run looks
   like. *Instead:* the lowest number that is free in both lists. Then a number whose chart
   or tag somebody deleted is given out again, to a release that comes out below existing
   ones, and whoever pulled the first content under that name has another. *Or:* overwrite
   what a failed run left in the registry: then a chart version that somebody may already
   have pulled changes its content.
4. **A release is two names in the registry, and nothing in git.** Image
   `ghcr.io/test-government/mobile-id-mock:vx.y.z` on a digest and chart `x.y.z`, which runs
   that digest. The workflow makes no git tag and no GitHub release, calls no API of the
   repository, and its token reads the repository and cannot write it (`contents: read`).
   Tag creation stays with the organisation's owners: `workflow_creates_tags` is not set for
   this repository.
   *Instead:* a git tag and a GitHub release per version, made by the workflow with its own
   token. The tag ruleset would have to open tag creation for this repository, and it would
   be open to every account that can write, not to the workflow alone. Such an account could
   then publish without a review: a tag `v…` pushed onto a commit whose own workflow file
   publishes on a tag runs that commit's scripts with a token that writes the packages, and
   what a commit's workflow file says cannot be changed afterwards. It could also take a
   version's tag before the workflow does, or race it, so that the tag of a version names a
   commit the version was not built from. With creation closed none of that can be done by
   anybody but an owner, and a workflow that cannot write the repository cannot be made to.
   *Instead:* an owner's tag on the commit after each release, to mark it. That is a person's
   step per merge, which is what point 1 removes, and a mark that is missing whenever the
   person is. *Or:* a token of a person or an App that may create tags, which is a secret to
   keep and to rotate, in a job that runs what was merged.
5. **Each artifact names its commit.** The image has the label
   `org.opencontainers.image.revision`, and the packaged chart the annotation of that name
   in its `Chart.yaml` (`scripts/chart-package.sh`), both with the commit that was built. A
   consumer reads the commit of a version from the registry, with `crane config` or
   `docker inspect` and with `helm show chart` (`docs/releasing.md`, "From a version to its
   commit"). The run's summary has the same facts as a table (image, digest, chart, commit,
   DEMO's version line), for as long as GitHub keeps the run. *Instead:* the git tag as the
   only place that says which commit a version is: then the answer is in the repository and
   not in what a cluster runs, and it is as good as the rule about who may write tags.
6. **The image tag is the last write, and it is what makes the release.** Order: the image by
   digest without a tag, fetched without a login, the scan of each platform, the chart
   `x.y.n` (default image `vx.y.n` at that digest) installed on kind, pushed and fetched
   without a login, then the image tag `vx.y.n`. An image tag `vx.y.n` therefore always has
   its chart, both can be pulled by anybody, and a chart never runs an image that needs a
   login. A chart without its image tag can exist, after a run that failed behind the
   chart's push: its number is used up and it is no release, but whatever lists the registry
   (Helm without `--version`, Renovate) sees it. The image it runs is the digest that was
   scanned and installed. *Instead:* the image tag first, which leaves versions whose chart
   does not exist.
7. **One run at a time.** The workflow has one concurrency group and does not cancel a run in
   progress, so two runs never choose a number at once. GitHub keeps one run waiting; a
   waiting run that a newer push supersedes is cancelled, and its commit is released as part
   of the newer one. A re-run joins the group as a new run does and can take a waiting run's
   place, so a run is not re-run while another waits. *Instead:* no group, and a registry
   that is asked to settle the race, which it cannot do for two names at once.
8. **A run that publishes nothing by rule ends green, and its commit waits for the next
   push.** The closed switch and a refused DEMO gate are as in 0009, point 14. There is no tag
   that could ask again: the next push to `main` that passes releases `main` as it is then.
9. **A re-run releases nothing**, as before: a failed release is repaired by the next push.

## Consequences

- A consumer names a version: image `ghcr.io/test-government/mobile-id-mock:vx.y.z@sha256:…`,
  chart `x.y.z`. Renovate and Helm can order them, and no `--devel` is needed.
- The repository shows no versions: no tags, no "Releases" on its page, no notes per release.
  The list of versions is the registry's (the packages' pages, `crane ls`), the commit of a
  version is in the artifact, and what changed between two versions is the history between
  their two commits. Nothing tells a consumer in words that a values key was renamed; the
  raised minor version says that something of the kind happened.
- `git describe` and `git checkout vx.y.z` do not work. A checkout of a version is a checkout
  of its commit.
- Merging is releasing. Whoever merges a pull request publishes a version, a dependency update
  included; with automerge on, an update of the automerge lane releases without a person.
- A patch number says "the next push", not "a fix": a merged feature is `x.y.(n+1)` unless its
  pull request raises the file. The promise of SemVer is kept by the person who merges.
- Numbers have gaps, and a gap is a failed run: `v0.1.4` after `v0.1.2` means a run for
  `0.1.3` failed behind its chart's push. The chart of such a run is in the registry's list.
- The first release needs both packages public, and a package can only be made public once
  it exists: an image package that comes out private costs one failed run, a chart package
  that does another, and the second leaves a chart `x.y.n` without a release.
- A change that touches only documents is a release too, with the same bytes of the mock
  under a new digest.
- The label `org.opencontainers.image.version` of an image is its release's `x.y.z`.
- A release that failed half-way cannot be finished, by the workflow or by a person: the next
  one takes a higher number.
- An account that can write to the repository still cannot publish by a tag: it cannot make
  one. What it can do with a branch and a workflow of its own is in `docs/pipeline.md`,
  "What these controls do not hold".
- `main` runs `e2e` twice per push: once as the gate, once on the pushed digest.

## Evidence

- The next version from what is taken: one above the highest, holes left, numbers compared
  as numbers, other minors and pre-releases ignored, the file's `z` as the floor, a raised
  minor starting at 0; that a file without `-SNAPSHOT` is refused; that a git tag in the
  repository takes no number; and that a name the registry's list left out ends the run
  before the build: `scripts/publish-test.sh`, the cases "version: …".
- The order with the image asked for without a login before the chart's push and the image
  tag last; a private image ending the run before any chart is pushed; a number left by a
  failed run never written; what a run leaves that fails at the image tag; a refused gate
  ending green and a failed one red; a re-run and any ref but `main` refused; the token given
  to the gate alone: the same script, the cases "release: …", against stand-ins for the
  registry.
- No call of `gh` in a release, no tag in the made-up repository after every run of the
  tests, and no line in `scripts/publish.sh` that could make, push or list one: the cases
  "release: gh is not called …" and "git: …". The facts in the run's summary: "summary: …".
- The workflow starts on a push to `main` only, one run at a time, and the token of its
  publishing job reads the repository and writes packages, no more: the cases "workflow: …".
- A published package runs `vx.y.z` at its digest, and no package is made of another form of
  version: `scripts/chart.sh`, "a published package runs the image it was built with, by
  digest". `helm show chart` of that package names the commit it was given, and no package
  is made for anything but a whole commit: "a published package names the commit it was
  built from". That the image is built with the label of the commit and the chart packaged
  with it: `scripts/publish-test.sh`, "release: the image's revision label is the commit that
  was built" and the case after it.
- Not shown: a release. No run has chosen a version against the registry, tagged a digest
  `vx.y.z` as a release, or written such a summary
  (`docs/pipeline.md`, "What this pipeline has not done even once"). That the organisation's
  ruleset refuses a tag from an account that is no owner is the organisation's to show, not
  this repository's.
