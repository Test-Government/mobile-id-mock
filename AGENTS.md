# Working in this repository

A mock of SK's Mobile-ID REST API for local use and CI. `README.md` says what it answers, how it is
configured and how it is compared with SK's DEMO service. How a change gets in (pull requests,
commit subjects, who merges) is the organisation's `CONTRIBUTING.md`, in
[Test-Government/.github](https://github.com/Test-Government/.github).

## Build and test

```sh
devbox run ci
```

That is the gate: `scripts/ci.sh`, one check per line. The JDK and the tools come from
`devbox.json` and `devbox.lock`, not from the machine. It needs no Docker, no cluster and no
credential, and it does not leave the machine beyond downloading dependencies and, for the
chart, the Kubernetes API schemas.

The Helm chart's checks are one of those lines, `scripts/chart.sh`: lint, render and validation
for every file in `helm/mobile-id-mock/ci/`, the unit tests in `helm/mobile-id-mock/tests/`,
chart-testing, and the comparisons that keep the chart and the mock in step (version, user id,
environment variables and their defaults, the generated README).

```sh
devbox run e2e
```

That is the half that needs Docker: `scripts/e2e.sh` builds the image and installs the chart on
a kind cluster of its own, after scanning the image (`scripts/image-scan.sh`). An agent session
without Docker cannot run it; say so, do not claim it.

Both report on a pull request (`ci / ci`, `e2e / ci`) and are the required checks of `main`,
by the organisation's tofu. On `main` publishing waits for both, and **a merge to `main` is a release**: the push
that passes is published under the next version, as an image and a chart in the registry and
nothing in git (`docs/releasing.md`). So a pull request is what a consumer gets, under its
title. `docs/pipeline.md` has the whole pipeline; read it before changing a script it names.
Releases have run, and the last section of that page says which steps have and which never
did: a claim that an update merged by itself, a re-run that publishes nothing or any other step it lists
as never done works is a claim nobody has checked.

`./gradlew build` is the part that compiles and tests. It rewrites `docs/openapi.json` from the
annotations in the code: commit what it wrote, never edit that file by hand.

## The mock is never wrong

A relying party that works against the mock has to work against DEMO. Where the mock answers
differently from DEMO, the mock has a defect, unless `README.md` lists the case under "Known
differences" or "Known gaps". The build holds the mock to this with three checks:

1. **SK's client accepts it.** `ClientAcceptanceSpec`: SK's `mid-rest-java-client` drives the
   certificate, signing and authentication flows, parses every answer with its own classes and
   validates the authentication.
2. **Its answers are DEMO's answers.** `demo/DemoFixtureSpec`: the request sequences of
   `demo/DemoCase` are sent to the mock, and the status, the bytes of the body and the headers
   `Content-Type`, `Connection` and `Allow` must be those in the fixtures
   (`src/test/resources/demo`), which hold what DEMO answered.
3. **Its certificates have the profile of DEMO's.** `demo/CertificateProfileSpec`: the profiles are
   in the fixtures. The build runs the round trip that proves the tests' certificates have them.
   The comparison of a certificate from ee-eid-test-pki is the last case of that spec. It needs a
   PKI to ask: `devbox run e2e` runs it against the PKI of its cluster, `./gradlew build` skips it
   (`README.md`, "Known gaps").

When one of them fails, the change is wrong, not the check. A comparison is never loosened to
make a build pass.

## Rules

- **NEVER call SK's DEMO service**: not from a build, a test, a script or a session, and not "just
  once" to look at an answer. Only the Gradle task `demoSync` does. It runs in the scheduled
  workflow (`demo-drift.yml`, through `scripts/demo-drift.sh`, which refuses to run anywhere
  else, in a fork and on a re-run) or when a person decides to run it, never because an agent
  did. On a CI machine the probe refuses unless that script started it (`demo/DemoGuard`). DEMO
  is shared with everyone who integrates Mobile-ID.
- **Never run `scripts/publish.sh`, and never weaken what stands before it**: the switch
  (`scripts/ok-flow.sh`), the DEMO gate (`scripts/drift-gate.sh`), "only this repository",
  "only the first attempt of a push to `main`", "one run at a time", "the image tag after the
  scan and the install, and last", "never write a tag or a version twice", "nothing is
  written to the repository: no git tag, no GitHub release, a token that reads it".
  A change to one of them says in its pull request why publishing is still safe, and
  `docs/pipeline.md` changes with it.
- **A change under `demo/` in the tests closes publishing** until a run of the DEMO check has
  been made with it: the verdict names the probe's code as well as the fixtures. Say so in the
  pull request.
- **An `sk-drift` issue is closed by a person.** Publishing is closed while one is open.
- **A change of behaviour cites its source**: the name of the fixture that holds DEMO's answer, or
  the section of SK's document that describes it, as `MID-API §n`. Without either, the behaviour is the mock's own
  choice and gets a line under "Known differences" in `README.md` in the same change.
- **A fixture is what DEMO answered.** Only the harvest (`demoSync -Pmode=harvest`) writes one.
- **Nothing of SK's test users outside `demo/Persona`**, the list the harvest's cases draw on: no
  phone number, identity number, name or certificate of theirs in a fixture, a test, a log, a
  document or a commit message. The mock's own accounts (`outcome/TestAccounts`) are what tests,
  examples and documents use.
- **No key material.** Certificates and keys come from ee-eid-test-pki at run time; tests make
  their own. Nothing of the kind is committed.
- **Files say what is true now.** History goes in the commit message. `README.md` changes in the
  same commit as the behaviour it describes.
- A person pushes changes under `.github/workflows/` and merges. Renovate's pull requests
  are the exception: GitHub merges them once both checks are green, unread, and each is a
  release (`docs/pipeline.md`, "A dependency update from pull request to release"). Never push
  to a branch `renovate/*`: an update that needs adapting gets a pull request of its own.
  Nobody tags, the workflow
  included: a release is an image tag and a chart version in the registry, and the repository
  has no tag for it. Creating a tag is an organisation owner's, and no release needs one.
- **An action is pinned by the commit of a release tag**, with the tag as a comment. Look the
  commit up (`git ls-remote https://github.com/<owner>/<repo> refs/tags/<tag>`), or take it from
  the organisation's shared job; never write one from memory. `devbox run ci` refuses an
  unpinned action (zizmor).
- **The version changes only as `docs/releasing.md` says**: it is `x.y.z-SNAPSHOT` in
  `build.gradle.kts` and `Chart.yaml`, always and in both, and a pull request changes it only
  to raise the minor or the major version. No file carries a release's version.

## The chart

- **The chart's version is the mock's.** `version` and `appVersion` in
  `helm/mobile-id-mock/Chart.yaml` change in the commit that changes `version` in
  `build.gradle.kts`, never alone.
- **A variable added to `MockConfig` gets a key in the chart in the same change**: under `config`
  in `values.yaml` and `values.schema.json`, with the mock's default, and a row in the
  configuration table of `README.md`. The gate compares all three.
- **`helm/mobile-id-mock/README.md` is generated.** Edit the comments in `values.yaml` or
  `README.md.gotmpl`, run `devbox run -- helm-docs --chart-search-root helm`, commit both.
- **Every refusal has a unit test**: a `fail` in a template and a rule in the schema alike.
- **`helm/mobile-id-mock/CRITERIA.md` stays true**: a change that meets or breaks a criterion
  changes its row.
- **Nothing of a deployment in the chart**: no hostname, registry, namespace or values file of an
  environment. Examples use `example.invalid`.

## `refs/`: SK's documentation

SK's API document, the wiki pages with its test numbers and environment, and the source of its
client can be had locally for reading: `./gradlew fetchRefs` downloads what `refs/SOURCES.tsv`
pins into `refs/`, which git ignores. It is SK's material: never commit it, never copy it into a
file here, cite it (`refs/README.md` says how). The build does not need it.

## Where a thing goes

| What | Where |
|---|---|
| What the mock does, its configuration, what it lacks | `README.md` |
| A check every change has to pass | `scripts/ci.sh`; for the chart `scripts/chart.sh`; on a cluster `scripts/e2e.sh` |
| A step of a workflow | a script under `scripts/`, called in one line; the workflow file holds triggers, permissions and pinned actions |
| How the pipeline works, what it proves, what it has never done | `docs/pipeline.md` |
| Versions, what is published under which name, how the minor or major version is raised | `docs/releasing.md` |
| How a dependency is updated, and what keeps one from merging by itself | `renovate.json` |
| How the mock is deployed on Kubernetes | `helm/mobile-id-mock/`, its README and `CRITERIA.md` |
| A decision that would otherwise be argued again | `docs/adr/`, one file each (its `README.md` has the format) |
| Anything private or about a project that uses the mock | not in this repository |
