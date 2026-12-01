# Versions and releases

How a version is set, what is published under which name, and how an owner releases. The
pipeline around it is in [pipeline.md](pipeline.md); the decision and its alternative in
[ADR 0009](adr/0009-candidates-from-main-releases-by-tag.md).

**Nothing is published today**: publishing is closed ([pipeline.md](pipeline.md#publishing-is-closed)).
This page describes what happens once it is open.

## The version

One version, in three places that a gate holds equal (`scripts/chart.sh`): `version` in
`build.gradle.kts`, and `version` and `appVersion` in `helm/mobile-id-mock/Chart.yaml`.

- Between releases it is `x.y.z-SNAPSHOT`: the version the next release will have.
- In the commit that is released it is `x.y.z`.
- No other form is accepted (`scripts/version.sh`).

`x.y.z` follows [SemVer](https://semver.org) for what a consumer relies on: the API the mock
answers, its environment variables, the chart's values keys. A removed or renamed values key or
variable is a major change; while the version is `0.y.z`, it is a minor one.

## What is published

| | Image `ghcr.io/test-government/mobile-id-mock` | Chart `oci://ghcr.io/test-government/charts/mobile-id-mock` |
|---|---|---|
| Every commit of `main` that passed everything (a candidate) | `sha-<7 digits of the commit>`, written last | `x.y.z-dev.<commit time, UTC>.g<7 digits of the commit>`, default image: that digest |
| A release | `vx.y.z`, the same digest as the candidate of the tagged commit | `x.y.z`, default image: `vx.y.z` at that digest |

- A chart `x.y.z-dev.…` is a SemVer pre-release of `x.y.z`: it sorts below the release it leads
  to, and a later commit sorts above an earlier one. Helm shows pre-releases only with `--devel`
  or an exact `--version`.
- No `latest`, no `v1`, no `v1.2`. The pipeline refuses to write a tag or a chart version
  twice.
- A candidate exists when the tag `sha-<commit>` does. The image is pushed by digest, without a
  tag, scanned, and installed on kind from the chart that runs it; that chart is pushed; and only
  then does the digest get the tag ([pipeline.md](pipeline.md#what-a-candidate-is-step-by-step)).
- A release is not built. The tag `vx.y.z` is put on the digest under `sha-<commit>`, and only
  if the chart `x.y.z-dev.…` of that commit exists and runs that digest.
- A tag that exists is never moved, and "exists" is asked strictly: a registry that does not
  answer "there is no such manifest" has not said that the tag is free, and the job ends.
- The image's label `org.opencontainers.image.version` therefore reads `x.y.z-dev.…` also under
  the tag `vx.y.z`. The release notes are what ties `vx.y.z` to its digest.
- Not signed, no SBOM, no provenance attestation. Pin the digest.

## Releasing

An owner does this; an agent can prepare the two pull requests.

1. **`main` is green and has a candidate** for its head: the summary of the `publish` run says
   "Published a candidate". A green run that says "Nothing was published" has none.
2. **The release commit.** A pull request with one commit, `build: release x.y.z`, that removes
   `-SNAPSHOT` in `build.gradle.kts` and sets `version` and `appVersion` in `Chart.yaml`, with
   the chart's README regenerated (`devbox run -- helm-docs --chart-search-root helm`). Merge it
   and wait for its `publish` run on `main`: that run makes the candidate the release will be.
3. **The tag.** On that merged commit: `git tag vx.y.z <commit> && git push origin vx.y.z`. The
   job `release` checks that the tag is on `main` and equals the version, passes the DEMO gate,
   takes the digest under `sha-<commit>`, holds it to the candidate's chart, scans both of its
   platforms once more, tags the digest, pushes chart `x.y.z` and drafts the GitHub release. A
   DEMO gate that refuses fails this job: a tag asked for a release there cannot be.
4. **The release notes.** The draft has the image, the digest, the chart and the commit. Write
   what changed for a relying party and which values keys were added, renamed or removed, then
   publish the draft.
5. **The next version.** A pull request with one commit, `build: start x.y.(z+1)-SNAPSHOT`,
   before anything else is merged. Until it is in, `candidate` fails on `main`: its builds would
   be `x.y.z-dev.…`, below a release that exists.

If the job `release` fails: it writes nothing twice and a re-run publishes nothing, so a
release that failed half-way is finished by hand or abandoned. Release the next patch version
from a commit that has a candidate; say in its notes what happened to the one before.

The tag never comes first. A tag on a commit whose version is `x.y.z-SNAPSHOT`, or on a commit
that is not on `main`, or whose candidate does not exist (no tag `sha-<commit>`, or no chart of
that commit that runs its digest), releases nothing.
