# 0011 A push to main that passes is a release, and the workflow gives it its version and its tag

Status: proposed 2026-12-03

Replaces points 1, 2, 3, 8 and 9 of [0009](0009-candidates-from-main-releases-by-tag.md), and
what its point 14 says about a tag. Each part names what an owner might choose instead.

## Context

The organisation allows two ways to release, one per repository: an owner's tag publishes, or a
merge publishes and the workflow makes the tag. Under the first, a merged change reaches a
consumer in two forms: at once as a build named by its commit, which nobody can order or read a
change from, and later as a version, when an owner has made two pull requests and a tag. A
consumer that wants versions waits for a person; a consumer that does not wait pins names that
say nothing.

What decides whether a commit of `main` may be rolled out is the same in both forms: the two
checks, the DEMO gate, the scan, the install on kind. A tag adds a person's decision to that,
and no check.

A version has to be found by the workflow then, and two things stand against the simple answer
"the last one plus one": a run can fail after it has pushed something, and two merges can
follow each other within minutes.

## Decision

1. **Every push to `main` that passes is a release.** The publishing job, after `ci` and `e2e`
   of the same run and the DEMO gate, publishes image `vx.y.z`, chart `x.y.z`, the git tag
   `vx.y.z` and the GitHub release. There is no build of `main` that is not a release, and no
   tag starts anything. *Instead:* an owner's tag releases a build that `main` published
   before (0009, point 1): a person decides each release, and consumers of `main` pin commits.
2. **The files say `x.y.z-SNAPSHOT`, always, and the workflow finds the number.** `x.y` and the
   lowest `z` are the file's (`build.gradle.kts`, `Chart.yaml`, held equal by the gate). A
   release is the lowest `x.y.n`, `n >= z`, that is free. A person raises the minor or the
   major version by a pull request that sets the file, for example to `0.2.0-SNAPSHOT`: that
   merge is release `0.2.0`. *Instead:* derive the step from the commit subjects
   (`feat:` a minor, `fix:` a patch, `!` a major). Then a subject decides what a consumer is
   promised, a wrong one cannot be taken back once it is a tag, and Renovate's subjects would
   have to be made to fit. *Or:* a commit by the workflow that raises the file after each
   release, which is a push to `main` by a token, past the pull request the ruleset asks for.
3. **Free means free in three places**: no git tag `vx.y.n`, no image tag `vx.y.n`, no chart
   `x.y.n`. The registry is asked strictly: only "there is no such manifest" is "free". A run
   that failed after it pushed something has used its number up; the next push takes the next
   one. Nothing is written twice, and a gap in the numbers is what a failed run looks like.
   *Instead:* count git tags only, and overwrite what a failed run left in the registry: then
   a chart version or an image tag that somebody may already have pulled changes its content.
4. **The git tag comes after the registry.** Order: the image by digest without a tag, the
   scan of each platform, the chart `x.y.n` (default image `vx.y.n` at that digest) installed
   on kind and pushed, both fetched without a login, the image tag, the git tag, the GitHub
   release. A git tag therefore always has its image and its chart. An image tag without a git
   tag can exist, after a run that failed at its last steps: its number is used up, and no
   release names it. *Instead:* tag the commit first, which leaves tags that promise an image
   that does not exist.
5. **The workflow makes the git tag through the API, with the job's own token** (`contents:
   write`), on the commit it built. No secret, no deploy key, no App. The organisation's tag
   ruleset has to let that token create a tag (`workflow_creates_tags` for this repository in
   its tofu); moving and deleting a tag stay with owners. *Instead:* a token of a person or an
   App, which is a secret to keep and to rotate.
6. **One run at a time.** The workflow has one concurrency group and does not cancel a run in
   progress, so two runs never look for a free number at once. GitHub keeps one run waiting;
   a waiting run that a newer push supersedes is cancelled, and its commit is released as
   part of the newer one. *Instead:* no group, and a registry that is asked to settle the
   race, which it cannot do for three names at once.
7. **The GitHub release is published at once**, with the image, its digest, the chart, the
   commit and DEMO's version line, followed by GitHub's generated notes: the pull requests
   merged since the release before. The words a relying party needs are the pull request's
   title. *Instead:* a draft a person completes (0009, point 9), which is a release nobody is
   told about until a person has time.
8. **A run that publishes nothing by rule ends green, and its commit waits for the next
   push.** The closed switch and a refused DEMO gate are as in 0009, point 14. There is no tag
   that could ask again: the next push to `main` that passes releases `main` as it is then.
9. **A re-run releases nothing**, as before: a failed release is repaired by the next push.

## Consequences

- A consumer names a version: image `ghcr.io/test-government/mobile-id-mock:vx.y.z@sha256:…`,
  chart `x.y.z`. Renovate and Helm can order them, and no `--devel` is needed.
- Merging is releasing. Whoever merges a pull request publishes a version, a dependency update
  included; with automerge on, an update of the automerge lane releases without a person.
- A patch number says "the next push", not "a fix": a merged feature is `x.y.(n+1)` unless its
  pull request raises the file. The promise of SemVer is kept by the person who merges.
- Numbers have gaps. `v0.1.4` after `v0.1.2` means a run for `0.1.3` failed behind its push.
- A change that touches only documents is a release too, with the same bytes of the mock
  under a new digest.
- The label `org.opencontainers.image.version` of an image is its release's `x.y.z`.
- A release that failed half-way cannot be finished: its number is passed over.
- `main` runs `e2e` twice per push: once as the gate, once on the pushed digest.

## Evidence

- The next version from what is taken, its bound, and that a file without `-SNAPSHOT` is
  refused: `scripts/publish-test.sh`, the cases "version: …".
- The order with the image tag, then the git tag, then the release; a number left by a failed
  run passed over and never written; a refused gate ending green and a failed one red; a
  re-run and any ref but `main` refused; the token given to the gate and to `gh` alone: the
  same script, the cases "release: …", against stand-ins for the registry and for `gh`, and a
  directory as the repository that holds the tags.
- The workflow starts on a push to `main` only, one run at a time: the cases "workflow: …".
- A published package runs `vx.y.z` at its digest, and no package is made of another form of
  version: `scripts/chart.sh`, "a published package runs the image it was built with, by
  digest".
- Not shown: a release. No run has chosen a version against the registry and the repository,
  made a git tag with the job's token, or published a GitHub release
  (`docs/pipeline.md`, "What this pipeline has not done even once").
