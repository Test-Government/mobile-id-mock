# Versions and releases

How a version is set, what is published under which name, and what a person does. The pipeline
around it is in [pipeline.md](pipeline.md); the decision and its alternatives in
[ADR 0011](adr/0011-a-merge-to-main-is-a-release.md).

**A merge to `main` is a release.** Every push to `main` that passes `ci`, `e2e` and the DEMO
gate is published under the next version. **A release is two names in the registry**: the
image tag `vx.y.z` and the chart `x.y.z`. Nothing of it is in git: the workflow makes no git
tag and no GitHub release, nobody tags, and no tag starts anything.

## The version

One version, in three places that a gate holds equal (`scripts/chart.sh`): `version` in
`build.gradle.kts`, and `version` and `appVersion` in `helm/mobile-id-mock/Chart.yaml`.

- In the files it is `x.y.z-SNAPSHOT`, always. No other form is accepted
  (`scripts/version.sh`), and no commit carries a release's version.
- The file gives `x.y` and the lowest `z`. A release is `x.y.n`, where `n` is **one more than
  the highest patch number that exists in `x.y`**, as an image tag `vx.y.n` or a chart
  `x.y.n`, and at least `z`. The publishing job lists the tags of both packages for it
  (`scripts/publish.sh`, "the version"), and nothing of the repository: a git tag takes no
  number. Other minors, pre-releases and names of any other form do not count.
- So with `0.1.0-SNAPSHOT` in the files the releases are `0.1.0`, `0.1.1`, `0.1.2`, …, one per
  push that passes, and the files do not change.
- The numbers only rise. A release is never lower than an image tag or a chart that exists in
  its `x.y`, and a number below the highest is never taken, whether something has it or not.
  A run that failed after it pushed a chart has used its number up, and the next push takes
  the next one. So a gap is a failed run: `v0.1.4` after `v0.1.2` means that a run for `0.1.3`
  failed on the way. Nothing is written a second time: the job asks for each name it is about
  to write, and ends if one exists.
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

Nothing else: no git tag, no GitHub release, no release notes. The run's summary on GitHub
has the image with its digest, the chart, the commit and DEMO's version line, for as long as
GitHub keeps the run.

- No `latest`, no `v1`, no `v1.2`, no tag named after a commit.
- A tag that exists is never moved and a chart version never replaced, and "exists" is asked
  strictly: a registry that does not answer "there is no such manifest" has not said that a
  name is free, and the job ends.
- **The image tag `vx.y.z` is what says that version `x.y.z` is a release.** It is written
  last, after image and chart exist and can be pulled without a login, so an image tag always
  has its chart ([pipeline.md](pipeline.md#what-a-release-is-step-by-step)). The other way
  round is possible, after a run that failed behind its chart's push: a chart `x.y.n` without
  the image tag `vx.y.n`. It is no release; do not use it. The registry lists it all the
  same: `helm install` and `helm pull` without `--version` take the highest chart version
  there is, and so does Renovate, also when it is a failed run's. Name the version of a
  release, and ask when in doubt: `crane digest ghcr.io/test-government/mobile-id-mock:vx.y.z`
  answers with a digest for a release and with "manifest unknown" for a chart that is none.
- The versions that exist are the registry's list: `crane ls
  ghcr.io/test-government/mobile-id-mock`, or the package's page on GitHub.
- The image's label `org.opencontainers.image.version` is `x.y.z`.
- Not signed, no SBOM, no provenance attestation. Pin the digest.
- The registry also holds builds named `sha-<commit>` (image) and `0.1.0-dev.…` (chart): the
  form in which `main` was published before the first release.

## From a version to its commit

No git tag names a version. The image and the chart name the commit they were built from
themselves, both as `org.opencontainers.image.revision`: a label of the image, an annotation
in the chart's `Chart.yaml`.

```sh
# the image: its configuration, from the registry
crane config --platform linux/amd64 ghcr.io/test-government/mobile-id-mock:vx.y.z \
    | jq --raw-output '.config.Labels["org.opencontainers.image.revision"]'

# or an image that was pulled
docker inspect --format '{{ index .Config.Labels "org.opencontainers.image.revision" }}' \
    ghcr.io/test-government/mobile-id-mock:vx.y.z

# the chart: the annotation in what Helm prints
helm show chart oci://ghcr.io/test-government/charts/mobile-id-mock --version x.y.z \
    | grep org.opencontainers.image.revision
```

Both platforms of an image have the same label. The chart of version `x.y.z` and the image
`vx.y.z` name the same commit: one run built both. With the commit, the source of a version
is `git checkout <commit>`, and what changed between two versions is
`git log <commit of the older>..<commit of the newer>`: the merges, each with the title of
its pull request, and with `-p -- helm/mobile-id-mock/values.yaml` the changes of the chart's
keys.

## What a person does

**Merge.** That is the release. Read the pull request's title before merging: the merge
commit carries it, and it is the only line a consumer has about the change.

**Look at the run.** The summary of the `publish` run on `main` says "Released `vx.y.z`", or
"Nothing was published" with the reason (the switch is closed, or the DEMO gate refused), or
the run is red. A commit whose run published nothing is not released later by itself: the next
push to `main` that passes releases `main` as it is then, that commit included.

**Nothing more.** There is nothing to edit afterwards: an image tag and a chart version are
never written again.

### Raising the minor or the major version

A pull request that sets the version in `build.gradle.kts` and `version` and `appVersion` in
`Chart.yaml` to the new line with patch 0, for example `0.2.0-SNAPSHOT`, with the chart's README
regenerated (`devbox run -- helm-docs --chart-search-root helm`). It is the pull request that
brings the change the new version stands for, or one of its own before it. Its merge is release
`0.2.0`, and the pushes after it are `0.2.1`, `0.2.2`, ….

The version in the files only rises. Set back to a line that has releases, the next release
would be one above that line's highest patch, published after a higher version.

### When a release fails

A re-run publishes nothing, by rule. Repair what failed and merge: the next push to `main`
releases. If nothing in the repository has to change (a registry that did not answer), the next
merge of anything does. What the failed run left, by how far it got:

| The run failed | What exists | What to do |
|---|---|---|
| before the chart was pushed: the gate, the build, the image not public, the scan, the install on kind | at most a digest without a tag | nothing; the next push takes the same number |
| at the chart's push, which the registry failed three times | the same, or chart `x.y.n` if the registry took a push it reported as failed | nothing; the next push takes the same number, or the next if the chart is there |
| after the chart was pushed: the chart not public, or the image tag, which the registry refused | chart `x.y.n` without the image tag `vx.y.n`: no release | nothing; the chart stays, and the next push takes the next number |
| where the job reads back the image tag it has just written | chart `x.y.n`, and whatever the registry has as `vx.y.n` | ask the registry, below |

Nothing a failed run left is finished by hand: no person tags a digest. Only the workflow
writes a version's names.

**A run that failed at its last line.** The job tags the digest and then asks the registry
for the tag. If that question fails, the tag may be there. `x.y.n` is a release exactly when
`crane digest ghcr.io/test-government/mobile-id-mock:vx.y.n` gives the digest that chart
`x.y.n` has as its default (`helm show values … --version x.y.n`, `image.digest`); only the
run's summary is missing then. The next push is `x.y.(n+1)` either way.

**Do not re-run a `publish` run while another one waits.** The runs share one concurrency
group, in which GitHub keeps one run waiting behind the one in progress. A re-run joins that
group like a new run: it can take the place of the waiting run of a newer push, which GitHub
then cancels. The re-run publishes nothing, so the newer commit is released only with the push
after it.

## What has to exist on GitHub

- **Nothing for tags.** A release needs no git tag, and the job's token cannot write the
  repository. Creating a tag stays with the organisation's owners.
- **Both packages on ghcr.io are public.** A new package may come out private; the job then
  fails with a message that names it. For the image that is before a chart is pushed, and the
  number is not used. For the chart it is after its push and before any tag: the chart stays,
  and its number is used up. An owner makes the package public (its settings on GitHub), and
  the next push releases.
