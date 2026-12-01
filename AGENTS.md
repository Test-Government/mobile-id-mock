# Working in this repository

A mock of SK's Mobile-ID REST API for local use and CI. `README.md` says what it answers, how it is
configured and how it is compared with SK's DEMO service. How a change gets in (pull requests,
commit subjects, who merges and who tags) is the organisation's `CONTRIBUTING.md`, in
[Test-Government/.github](https://github.com/Test-Government/.github).

## Build and test

```sh
devbox run ci
```

That is the gate, and the only thing CI runs: `scripts/ci.sh`, one check per line. The JDK and the
tools come from `devbox.json` and `devbox.lock`, not from the machine. It needs no Docker, no
cluster and no credential, and it does not leave the machine beyond downloading dependencies.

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
   The comparison of a certificate from ee-eid-test-pki is written and skipped until that PKI
   issues Mobile-ID certificates (`README.md`, "Known gaps").

When one of them fails, the change is wrong, not the check. A comparison is never loosened to
make a build pass.

## Rules

- **NEVER call SK's DEMO service**: not from a build, a test, a script or a session, and not "just
  once" to look at an answer. Only the Gradle task `demoSync` does. It runs in a scheduled
  workflow or when a person decides to run it, never because an agent did. DEMO is shared with
  everyone who integrates Mobile-ID.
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
- A person pushes changes under `.github/workflows/`, merges and tags.

## `refs/`: SK's documentation

SK's API document, the wiki pages with its test numbers and environment, and the source of its
client can be had locally for reading: `./gradlew fetchRefs` downloads what `refs/SOURCES.tsv`
pins into `refs/`, which git ignores. It is SK's material: never commit it, never copy it into a
file here, cite it (`refs/README.md` says how). The build does not need it.

## Where a thing goes

| What | Where |
|---|---|
| What the mock does, its configuration, what it lacks | `README.md` |
| A check every change has to pass | `scripts/ci.sh` |
| A decision that would otherwise be argued again | `docs/adr/`, one file each (its `README.md` has the format) |
| Anything private or about a project that uses the mock | not in this repository |
