# 0009 Every green commit of main is a candidate; an owner's tag releases a candidate without building it again

Status: proposed 2026-11-27; points 1, 2, 3, 8 and 9, and what point 14 says about a tag,
replaced by [0011](0011-a-merge-to-main-is-a-release.md). The other points stand, and the job
they call `candidate` is `release`.

Each part names what an owner might choose instead.

## Context

The pipeline has to carry a dependency update from a pull request to something a cluster can
run, with the checks as the only gate, and a green pipeline has to mean "safe to roll out". The
organisation allows two ways to release, one per repository: an owner's tag publishes, or a
merge publishes and the workflow makes the tag. It forbids a `latest` tag, a publish that is not
the first attempt of a push, and a publishing workflow that can be started by hand on a branch.
Its shared CI job runs code from a branch and therefore has a read-only token and no secret.

A required check guards a merge. A push to `main` is what publishes, and nothing in a ruleset
ties the two together.

## Decision

1. **Candidates and releases.** Every commit of `main` whose checks pass is published as a
   candidate: image `sha-<7 digits of the commit>` and chart `x.y.z-dev.<commit time>.g<commit>`,
   whose default image is that image's digest. An owner's tag `vx.y.z` releases: it gives the
   candidate of the tagged commit the tag `vx.y.z`, publishes chart `x.y.z` and drafts the
   GitHub release. *Instead:* a version per merge, with the workflow making the tag (the
   organisation's second model). Then an update releases itself and no owner decides; the tag
   ruleset would have to open tag creation.
2. **A release is not built.** The job on a tag builds nothing; it fails when the tagged commit
   has no candidate. What is released is what was scanned and installed on a cluster. *Instead:*
   build on the tag, which releases bytes nothing has run.
3. **The tag `sha-<commit>` is the candidate, and it is written last.** The image is pushed by
   digest without a tag, scanned, installed on kind and its chart pushed before the digest gets
   the tag, so a job that fails on the way leaves no candidate. The release requires the tag
   and, as a second witness, the chart of that commit running the same digest. *Instead:* tag at
   the push and trust that the job went on; then a tag exists for a commit whose install on
   kind failed, and a release would take it.
4. **Publishing waits for the checks of its own commit.** On `main`, `ci` and `e2e` run as jobs
   of the publishing workflow and the publishing job needs both. They do not run a second time
   in workflows of their own: `ci.yml` and `e2e.yml` are for pull requests. *Instead:* trust
   that a merged commit was checked as a pull request. It was, against an up-to-date `main`
   when the ruleset says so; but a ruleset can change, and an owner's direct push would publish
   unchecked.
5. **Two scripts.** `devbox run ci` runs anywhere; `devbox run e2e` needs Docker and is a
   second check, meant to be required like the first. *Instead:* the cluster inside `ci`, which makes the one gate
   unrunnable where there is no Docker, an agent's session included.
6. **The image is built from the `Dockerfile`**, once for linux/amd64 and linux/arm64.
   *Instead:* buildpacks from the jar.
7. **The candidate job builds its own image.** The `e2e` job's image cannot be handed to
   another job of the organisation's shared workflow, so the publishing job builds, pushes by
   digest, scans each platform, and installs on kind the packaged chart that runs that digest,
   which the node pulls from the registry. The chart file that was installed is the one pushed.
8. **Versions.** `main` carries `x.y.z-SNAPSHOT`, the next release. A release commit sets
   `x.y.z`, the tag follows on that commit, and the next commit sets the next `-SNAPSHOT`
   (`docs/releasing.md`). The dev chart version is a SemVer pre-release of the next release.
   *Instead:* derive the version from the tag alone and keep none in the files; the chart's
   version would then be unknown to a checkout.
9. **The GitHub release is a draft** with the facts filled in. A person writes what changed and
   publishes it. *Instead:* publish it at once with generated notes.
10. **No signature, no SBOM, no provenance attestation yet.** *Instead:* produce them in the
   candidate job, which needs `id-token: write` and a decision on who verifies.
11. **The publishing workflow is this repository's own.** *Instead:* a reusable one in the
    organisation's `.github`, once a second repository needs the same.
12. **Publishing is switched by a constant, `OK_FLOW` in `scripts/ok-flow.sh`**, the same one that
    puts the `OK` flows and the certificate checks into `e2e`. *Instead:* a repository variable,
    which an owner can flip without a pull request and without those checks running.
13. **The Renovate configuration is this repository's own**, with runtime patch updates in the
    automerge lane. The lane is a label, and automerge itself is off until the organisation's
    side exists (`docs/pipeline.md`, "Switching automerge on"). *Instead:* a shared preset in
    `.github`; patch updates of runtime libraries reviewed by a person.
14. **A publishing job that publishes nothing by rule ends green.** The closed switch and a
    DEMO gate that refuses are not defects of the commit: the job says "Nothing was published"
    with the reason and ends well. A gate that could not work, and everything after the gate,
    fails the job. A tag fails in both cases: it asked for a release. *Instead:* red whenever
    nothing was published, which turns `main` red on every push for as long as DEMO differs.

## Consequences

- A consumer who follows `main` gets every merged update as an image by digest and a chart that
  runs it, minutes after the merge, and can pin either.
- A release costs an owner two small pull requests and a tag, and nothing is built for it.
- `main` runs `e2e` twice per push: once as the gate, once on the pushed digest.
- A push whose candidate job fails leaves that commit without a candidate. It cannot be
  repaired by a re-run; the next commit publishes. A tag on such a commit is refused.
- The first push after the switch opens will probably fail at "cannot be pulled without a
  login": a new package may be private until an owner makes it public. That one run pushes
  both packages and names both, so one round is enough.
- A job that fails after its push leaves an untagged digest, and perhaps a chart
  `x.y.z-dev.…`, in the registry. Neither is a candidate.
- A green run on `main` does not by itself mean "published": the summary says which.
- The image's version label under a release tag is the candidate's `x.y.z-dev.…`.

## Evidence

- The versions and the closed switch: `scripts/publish-test.sh`.
- The order of a candidate with the tag last, what a release requires, a refused gate ending
  green and a failed one red, nothing written twice or on a registry's unclear answer: the
  same script, the cases "candidate: …" and "release: …", against stand-ins for the registry.
- A published package runs its image by digest: `scripts/chart.sh`, "a published package runs
  the image it was built with, by digest".
- The workflows are well formed, their actions pinned and their tokens no wider than stated:
  `scripts/ci.sh`, "actionlint", "zizmor".
- Not shown: everything else. No part of publishing has run (`docs/pipeline.md`, "What this
  pipeline has not done even once").
