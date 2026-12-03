# Versions and releases

How a version is set, what is published under which name, and what a person does. The pipeline
around it is in [pipeline.md](pipeline.md); the decision and its alternatives in
[ADR 0011](adr/0011-a-merge-to-main-is-a-release.md).

**A merge to `main` is a release.** Every push to `main` that passes `ci`, `e2e` and the DEMO
gate is published under the next version, and the workflow makes the tag. Nobody tags, and no
tag starts anything.

## The version

One version, in three places that a gate holds equal (`scripts/chart.sh`): `version` in
`build.gradle.kts`, and `version` and `appVersion` in `helm/mobile-id-mock/Chart.yaml`.

- In the files it is `x.y.z-SNAPSHOT`, always. No other form is accepted
  (`scripts/version.sh`), and no commit carries a release's version.
- The file gives `x.y` and the lowest `z`. A release is the lowest `x.y.n`, with `n` at least
  `z`, that is **free**: there is no git tag `vx.y.n`, no image tag `vx.y.n` and no chart
  `x.y.n`. The publishing job finds it (`scripts/publish.sh`, "the version").
- So with `0.1.0-SNAPSHOT` in the files the releases are `0.1.0`, `0.1.1`, `0.1.2`, …, one per
  push that passes, and the files do not change.
- A number is used once. A run that failed after it pushed an image tag or a chart has used its
  number up, and the next push takes the next one: `v0.1.4` after `v0.1.2` means that a run for
  `0.1.3` failed on the way. Nothing is written a second time.

`x.y.z` follows [SemVer](https://semver.org) for what a consumer relies on: the API the mock
answers, its environment variables, the chart's values keys. A removed or renamed values key or
variable is a major change; while the version is `0.y.z`, it is a minor one. The workflow only
counts `z`: **whoever merges a change that is more than a patch raises the version in the same
pull request** ([below](#raising-the-minor-or-the-major-version)).

## What is published

For every push to `main` that passes everything:

| | Name |
|---|---|
| Image | `ghcr.io/test-government/mobile-id-mock:vx.y.z`, for linux/amd64 and linux/arm64. Pin it with its digest: `…:vx.y.z@sha256:…` |
| Chart | `oci://ghcr.io/test-government/charts/mobile-id-mock` version `x.y.z`; its default image is `vx.y.z` at that digest |
| Git tag | `vx.y.z`, on the commit that was built |
| GitHub release | `vx.y.z`, published: the image with its digest, the chart, the commit, DEMO's version line, and GitHub's list of the pull requests merged since the release before |

- No `latest`, no `v1`, no `v1.2`, no tag named after a commit.
- A tag that exists is never moved and a chart version never replaced, and "exists" is asked
  strictly: a registry that does not answer "there is no such manifest" has not said that a
  name is free, and the job ends.
- The git tag is made after image and chart exist and can be pulled without a login, so a git
  tag always has both ([pipeline.md](pipeline.md#what-a-release-is-step-by-step)). The other
  way round is possible, after a run that failed at its last steps: an image tag or a chart
  without a git tag and without a GitHub release. No release names it; do not use it.
- The image's label `org.opencontainers.image.version` is `x.y.z`.
- Not signed, no SBOM, no provenance attestation. Pin the digest.
- The registry also holds builds named `sha-<commit>` (image) and `0.1.0-dev.…` (chart): the
  form in which `main` was published before the first release.

## What a person does

**Merge.** That is the release. Read the pull request's title before merging: it is the line
of the release notes.

**Look at the run.** The summary of the `publish` run on `main` says "Released `vx.y.z`", or
"Nothing was published" with the reason (the switch is closed, or the DEMO gate refused), or
the run is red. A commit whose run published nothing is not released later by itself: the next
push to `main` that passes releases `main` as it is then, that commit included.

**Nothing more.** The words of a release can be edited on GitHub afterwards; the tag, the image
and the chart cannot.

### Raising the minor or the major version

A pull request that sets the version in `build.gradle.kts` and `version` and `appVersion` in
`Chart.yaml` to the new line with patch 0, for example `0.2.0-SNAPSHOT`, with the chart's README
regenerated (`devbox run -- helm-docs --chart-search-root helm`). It is the pull request that
brings the change the new version stands for, or one of its own before it. Its merge is release
`0.2.0`, and the pushes after it are `0.2.1`, `0.2.2`, ….

The version in the files only rises. Set back to a line that has releases, the next release
would be that line's next free patch, published after and marked "latest" above a higher
version.

### When a release fails

A re-run publishes nothing, by rule, and a number that a failed run left something under is
not used again. Repair what failed and merge: the next push to `main` is the next version. If
nothing in the repository has to change (a registry that did not answer), the next merge of
anything releases.

## What has to exist on GitHub

- **The tag ruleset lets the workflow create a tag**: `workflow_creates_tags = true` for this
  repository in the organisation's tofu (`Test-Government/.github`,
  `tofu/github/variables.tf`), applied by an owner. Without it the job fails at the git tag,
  after image and chart are published, and every push uses up a number. Moving and deleting a
  tag stay with owners.
- **Both packages on ghcr.io are public.** A new package may come out private; the job then
  fails with a message that names it, before any tag.
