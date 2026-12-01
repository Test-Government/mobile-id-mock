# 0006 SK's documentation is cited from a pinned reading copy, not copied into the repository

Status: proposed 2026-11-27

## Context

Part of the mock's contract is prose: SK's API document, its wiki and the source of its client.
Code and decisions refer to it by section number, and a section number means nothing without the
revision it was read in: the document is a file in a repository that changes.

Keeping a copy in the repository would settle the revision. But the API document and the wiki
state no licence, a copy goes stale silently, and text that sits in the repository gets pasted
into comments and documents until nobody can tell SK's words from ours.

## Decision

- `refs/` holds reading copies and is ignored by git, except `refs/README.md` and the manifest
  `refs/SOURCES.tsv`.
- The manifest pins each source: the address, the commit, the SHA-256 of the download, what
  licence SK states, and the name citations use.
- `./gradlew fetchRefs` fills the directory from the manifest and refuses a download whose
  checksum differs. It is outside `build`, `check` and `devbox run ci`.
- A citation is `<cited-as> §n`. What the mock does, and why, is written in our own words.

## Consequences

- A clone has no copy of SK's text; reading a cited section offline takes one run of `fetchRefs`.
- The build cannot depend on `refs/`, so nothing checks the mock against SK's document
  mechanically. The fixtures and SK's client do that work.
- An edited wiki page fails the next `fetchRefs` for that row. For the page of test numbers that
  failure is the notice that the harvest's personas may be out of date.
- A wiki page cannot be pinned to a revision by its address, only by checksum, so an earlier
  revision cannot be fetched again once SK edits the page.
- A checksum of an archive that GitHub generates can change without the content changing; the
  commit in `ref` is then the fixed point to compare against.

## Evidence

- Sources and their pins: `refs/SOURCES.tsv`.
- No licence file and no licence statement in the API document's repository and on the pinned
  wiki pages; the MIT licence in the client's repository (`MID-CLIENT`, `LICENSE`).
- The address forms that work, each fetched once with `fetchRefs`:
  `codeload.github.com/<owner>/<repo>/tar.gz/<commit>` for a repository,
  `raw.githubusercontent.com/wiki/<owner>/<repo>/<Page>.md` for a wiki page. A wiki's repository
  has no archive address.
