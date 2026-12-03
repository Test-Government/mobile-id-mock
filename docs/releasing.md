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
- The file gives `x.y` and the lowest `z`. A release is `x.y.n`, where `n` is **one more than
  the highest patch number that exists in `x.y`**, as a git tag `vx.y.n`, an image tag `vx.y.n`
  or a chart `x.y.n`, and at least `z`. The publishing job lists the repository's tags and the
  tags of both packages for it (`scripts/publish.sh`, "the version"). Other minors,
  pre-releases and names of any other form do not count.
- So with `0.1.0-SNAPSHOT` in the files the releases are `0.1.0`, `0.1.1`, `0.1.2`, …, one per
  push that passes, and the files do not change.
- The numbers only rise. A release is never lower than a git tag, an image tag or a chart that
  exists in its `x.y`, and a number below the highest is never taken, whether something has it
  or not. A run that failed after it pushed a chart or an image tag has used its number up, and
  the next push takes the next one. So a gap is a failed run: `v0.1.4` after `v0.1.2` means
  that a run for `0.1.3` failed on the way. Nothing is written a second time: the job asks for
  each name it is about to write, and ends if one exists.
- What a failed run left stays in the registry. Deleting it does not bring its number back,
  with one exception: while it is the highest of its `x.y`, the next release takes the number
  again. Leave it.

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
  without a git tag and without a GitHub release. No release names it; do not use it. The
  registry lists it all the same: `helm install` and `helm pull` without `--version` take the
  highest chart version there is, and so does Renovate, also when it is a failed run's. Name
  the version of a release.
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
would be one above that line's highest patch, published after and marked "latest" above a
higher version.

### When a release fails

A re-run publishes nothing, by rule. Repair what failed and merge: the next push to `main`
releases. If nothing in the repository has to change (a registry that did not answer), the next
merge of anything does. What the failed run left, by how far it got:

| The run failed | What exists | What to do |
|---|---|---|
| before the chart was pushed: the gate, the build, the image not public, the scan, the install on kind | at most a digest without a name | nothing; the next push takes the same number |
| at the chart's push, which the registry failed three times | the same, or chart `x.y.n` if the registry took a push it reported as failed | nothing; the next push takes the same number, or the next if the chart is there |
| after the chart was pushed and before the git tag: the chart not public, the image tag, a git tag that GitHub refused | chart `x.y.n`, with or without image tag `vx.y.n` | nothing; they stay, and the next push takes the next number |
| at the GitHub release, or where the job looks at the git tag it has just made | image tag, chart and git tag `vx.y.n`, and no GitHub release | an owner makes the release by hand, below |

**A git tag without a GitHub release.** `vx.y.n` is then complete but for the release: the
image, the chart and the tag are those of the commit, and nothing announces them. An owner
looks at the tag (`git ls-remote --tags origin vx.y.n` names the run's commit) and makes the
release:

```sh
gh release create vx.y.n --repo Test-Government/mobile-id-mock --verify-tag --generate-notes
```

The table of facts that the workflow puts before GitHub's notes is missing then; an owner can
add it by editing the release. The image's digest is what the registry gives for the tag
(`crane digest ghcr.io/test-government/mobile-id-mock:vx.y.n`). The next push is `x.y.(n+1)`
either way.

**Do not re-run a `publish` run while another one waits.** The runs share one concurrency
group, in which GitHub keeps one run waiting behind the one in progress. A re-run joins that
group like a new run: it can take the place of the waiting run of a newer push, which GitHub
then cancels. The re-run publishes nothing, so the newer commit is released only with the push
after it.

## What has to exist on GitHub

- **The tag ruleset lets the workflow create a tag**: `workflow_creates_tags = true` for this
  repository in the organisation's tofu (`Test-Government/.github`,
  `tofu/github/variables.tf`), applied by an owner. Without it the job fails at the git tag,
  after image and chart are published, and every push uses up a number. Moving and deleting a
  tag stay with owners.
- **Both packages on ghcr.io are public.** A new package may come out private; the job then
  fails with a message that names it. For the image that is before a chart is pushed, and the
  number is not used. For the chart it is after its push and before any tag: the chart stays,
  and its number is used up. An owner makes the package public (its settings on GitHub), and
  the next push releases.
