# Decisions

One file per decision, numbered. A record is `proposed`, with the date it was written, until an
owner has reviewed it; the owner sets it to `accepted`, with that date. A record is not edited
after it is accepted, except its status when a later one replaces it: the status then names
the record that does, and which points it replaces when it is not all of them. Format: context,
decision, consequences, and the evidence the decision rests on. Write one when a choice would
otherwise be argued again or quietly undone; anything smaller is a commit message.

Evidence is cited by name:

- a fixture by its file name without `.json`, under `src/test/resources/demo`: what SK's DEMO
  service answered;
- a spec or class by its name, under `src/test/groovy` or `src/main/java`;
- a case of the chart's unit tests by its suite and name, under `helm/mobile-id-mock/tests`, and a
  step of a script under `scripts/` by what it prints;
- SK's API document as `MID-API §n`: section `n` of the `README.md` of
  [SK-EID/MID](https://github.com/SK-EID/MID). `refs/SOURCES.tsv` has the revision the sections
  were read in and the names of SK's other material (`refs/README.md`).

| ADR | Title | Status |
|---|---|---|
| [0001](0001-own-test-accounts.md) | The mock has its own test accounts, not DEMO's users | proposed 2026-11-27; in part replaced by 0012 |
| [0002](0002-fixtures-hold-answers-not-users.md) | A fixture holds the raw answer with placeholders, certificate profiles and signature facts | proposed 2026-11-27 |
| [0003](0003-no-framework-default-on-the-wire.md) | Nothing on the wire is a framework's default | proposed 2026-11-27 |
| [0004](0004-certificates-from-the-test-pki.md) | Certificates come from ee-eid-test-pki at run time; the mock holds no key material | proposed 2026-11-27; in part replaced by 0014 |
| [0005](0005-own-choices-are-listed.md) | Where DEMO's answer is not known, the mock's choice is listed in the README | proposed 2026-11-27 |
| [0006](0006-sk-documentation-is-not-copied.md) | SK's documentation is cited from a pinned reading copy, not copied into the repository | proposed 2026-11-27 |
| [0007](0007-the-chart-follows-the-mock.md) | The chart runs one pod, asks for the PKI's address and names settings as the mock does | proposed 2026-11-27 |
| [0008](0008-a-stopped-mock-finishes-its-open-requests.md) | A stopped mock finishes its open requests for a bounded time, and the chart's grace period covers it | proposed 2026-11-27 |
| [0009](0009-candidates-from-main-releases-by-tag.md) | Every green commit of main is a candidate; an owner's tag releases a candidate without building it again | proposed 2026-11-27; in part replaced by 0011 |
| [0010](0010-a-fresh-match-with-demo-gates-publishing.md) | Nothing is published without a fresh match with DEMO, and one differing run is drift | proposed 2026-11-27 |
| [0011](0011-a-merge-to-main-is-a-release.md) | A push to main that passes is a release: a version in the registry, and nothing in git | proposed 2026-12-03 |
| [0012](0012-accounts-added-at-run-time.md) | Accounts can be added and replaced at run time over an admin API; a reset sets the built-in ones back | proposed 2026-12-14; in part replaced by 0013 |
| [0013](0013-accounts-from-a-file-at-start.md) | A mock can start with accounts from a file, and a reset goes back to them | proposed 2026-12-16 |
| [0014](0014-an-added-account-names-its-ca.md) | An added account can name the CA of the PKI that issues its certificates | proposed 2026-12-16 |
| [0015](0015-the-version-line-is-compared-by-its-form.md) | The version line is compared by its form, and the mock's numbers are those of its own build | proposed 2026-12-28 |
