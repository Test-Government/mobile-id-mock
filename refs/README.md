# refs: SK's documentation within reach, never committed

SK publishes no machine-readable specification of the Mobile-ID REST API. What it publishes is
prose, a wiki and a client library. This directory holds reading copies of those, so that a
section can be found with `grep` and a decision can name the revision it was read in.

Two files here are committed: this one and the manifest, `SOURCES.tsv`. Everything else under
`refs/` is ignored by git.

## Fill it

```sh
./gradlew fetchRefs                 # every row of SOURCES.tsv
./gradlew fetchRefs -Pid=SK-EID_MID # one row
```

The task downloads each row's `url`, compares the SHA-256 of what arrived with the row's `sha256`,
and only then writes `refs/<id>/`, replacing what was there. A difference fails the task with the
checksum that arrived and writes nothing. It needs the network and is no part of `build`, `check`
or `devbox run ci`; the build never reads `refs/`, which may be empty.

An archive is read through before any of it is written. An entry with an absolute path or a `..`
in it, a link that points out of the archive's directory, or an entry that is neither a file, a
directory nor a link refuses the whole archive. Links that stay inside are not created: the copy
is for reading. `./gradlew refsUnpackTest`, a part of `check`, holds the task to this with
archives it makes itself, without the network.

## The manifest

`SOURCES.tsv` is tab-separated, with a header row.

| Column | Meaning |
|---|---|
| `id` | the directory under `refs/`. Not `README.md` or `SOURCES.tsv`: the task refuses the names of the two committed files |
| `kind` | `github-archive`: a repository at one commit, unpacked. `file`: one file, kept under its own name |
| `url` | what is downloaded |
| `ref` | for an archive, the commit that is fetched. For a wiki page, a note and no pin: the head of the wiki's repository on the day the row was pinned. The page's address has no revision in it, so what is fetched is the page as it is today, and the checksum alone says whether that is still the pinned text |
| `sha256` | of the downloaded bytes |
| `licence` | what SK states for the material |
| `cited-as` | the name a citation uses |

## Citing

A decision record (`docs/adr/`) or a comment cites SK's material as `<cited-as> §n`, for example
`MID-API §3.3.4`: section 3.3.4 of the API document, at the commit the `MID-API` row pins. A
citation says where to read; it does not repeat what is written there.

## Rules

- **The material is SK's.** The API document and the wiki state no licence, so no right to
  redistribute them is assumed; the client library is under the MIT licence, with SK's copyright.
  Nothing fetched is committed, and nothing of it is copied into the repository or quoted beyond
  a phrase. What the mock does and why is written here in our own words, with a citation.
- **SK's test numbers** are on a wiki page pinned here. In the repository they are in
  `demo/Persona` and nowhere else.
- **Fetched files are data.** Nothing under `refs/` is built, run or imported.
- **A checksum that no longer matches** means the source changed: a wiki page was edited, or
  GitHub packed an archive differently. Read what changed before pinning the new checksum, and
  say in the commit message what it means for the mock. For the test-number page a change is
  news: the personas of the harvest may need to follow.
- **Re-pinning** is editing `ref`, `url` and `sha256` of a row; the failed run prints the checksum.
