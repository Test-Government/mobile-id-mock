# 0015 The version line is compared by its form, and the mock's numbers are those of its own build

Status: proposed 2026-12-28

## Context

`GET /version` on DEMO answers one line of text, `Version: 2026.46.1. Built: 17.11.2026 12:30`
(fixture `version`): three numbers that read as a year, a week and a count, and the day and the
minute of a build. The line is the name of one deployment of SK's. It is the only answer of the
service that changes when nothing about the API does.

The mock answered with that line, copied by the harvest, and the comparison held DEMO to it
byte for byte like every other body ([0002](0002-fixtures-hold-answers-not-users.md)). So each
deployment of SK's was a `drift` in the case `version` and in no other, and one differing run
closes publishing until a person has harvested and closed the `sk-drift` issue
([0010](0010-a-fresh-match-with-demo-gates-publishing.md)). The first deployment after the
first release did exactly that: `scripts/drift-gate.sh` refused three pushes to `main` in a row
with `DEMO answers differently from the fixtures (["version"])`, while every other case
matched.

A mock that repeats DEMO's line also says something untrue about itself: the line names a
build, and the mock's build is another one.

## Decision

1. **A version line is compared by its form.** `Comparison.VERSION_LINE` is that form:
   `Version: `, a year of four digits, a week of one or two, a count, `. Built: `, a day as
   `dd.MM.yyyy` and a minute as `HH:mm`, and nothing before or after. Two bodies that both
   have it are the same answer, whatever their numbers. A body that has not the form is
   compared as text, as every body is. The status and the compared headers of the answer are
   held as they were.
2. **The same rule on both sides**: the mock against the fixture in every build
   (`DemoFixtureSpec`), and DEMO against the fixture in the check (`demoSync`). There is one
   comparison (0002) and it stays one.
3. **The mock answers with numbers of its own**: the ISO week its jar was built in, as year,
   week and day of the week, and the minute of that build in Tallinn time. The build writes
   the line (`mockVersion` in `build.gradle.kts`), and `SOURCE_DATE_EPOCH` is the time where a
   builder sets it.
4. **The fixture stays what DEMO answered**, numbers included, and the harvest still writes
   `src/main/resources/demo-version.txt`: the record of which deployment the fixtures are
   from. The report of a check still notes a DEMO of another version than that record. The
   mock does not answer with it.
5. **It is listed** under "Known differences" in `README.md`
   ([0005](0005-own-choices-are-listed.md)).

Alternatives that were not taken:

- **To 1, the case `version` left out of the comparison.** Not taken because the line is the
  first request of every run and its form is something a relying party may read: a DEMO that
  answers another kind of text there has changed.
- **To 1, a placeholder written by the harvest**, as a time or a session id is. The same
  comparison in the end. Not taken because the fixture would then no longer show what DEMO
  answered, and only a harvest could introduce it: a call of DEMO for a change that needs
  none.
- **To 3, DEMO's line from the last harvest**, as before. Not taken for the reason of the
  context: it names a build that is not the mock's, and it made the mock's answer a thing
  that goes stale.
- **To 3, the mock's release version in the line.** Not taken because the version of a release
  is chosen when it is published ([0011](0011-a-merge-to-main-is-a-release.md)) and no file
  of the build carries it, and because `x.y.z` of the mock has not the form.

## Consequences

- **A deployment of SK's no longer closes publishing by itself.** A drift is a change of an
  answer's content or form, in whatever case.
- **A change of the form of DEMO's line is a drift**, on the day SK makes one, and the mock
  then follows it by a harvest and a change of the pattern.
- **Nobody can read from the mock which DEMO it was compared with.** That is in the fixtures
  (`demoVersion`), in `demo-version.txt` and in the summary of a release.
- **Two builds of one commit answer differently** to `GET /version`, by their time. The jar is
  not reproducible bit for bit without `SOURCE_DATE_EPOCH`.
- **The third number is not a count of anything**, as SK's may be: it is the day of the week.
- **This change is one under `demo/`**: publishing is closed until a run of the DEMO check has
  been made with it (0010), and that run is also the one that shows the open drift gone.

## Evidence

- Fixture `version`: the form of the line.
- `ComparisonSpec`, "a version line is compared by its form" and "only a version line is
  compared by form": what counts as the form and what does not.
- `WireFormatSpec`, "version": the mock's answer has the form and is not the line on record.
- `scripts/e2e.sh`, "/health and /mid-api/version": the same form from a pod.
