# 0010 Nothing is published without a fresh match with DEMO, and one differing run is drift

Status: proposed 2026-11-27

## Context

The build holds the mock to the fixtures. The fixtures are what SK's DEMO service answered on
the day of the harvest, and DEMO changes without notice. A mock published after such a change
is wrong while every check is green.

DEMO is a shared service. It is asked rarely, a few requests at a time, never in parallel and
never again because an answer was unwelcome.

One odd answer of a shared service can look like a change of it. A rule that reports drift
only when two runs in a row agree would spare that alarm, and is the alternative to decision 4.

Between a GitHub runner and DEMO there may be something that answers in DEMO's place: a filter,
a rate limit, a maintenance page. And the probe is code: it can break, and so can the workflow
around it.

## Decision

1. **A scheduled workflow compares DEMO with the fixtures weekly** and keeps a verdict: `match`,
   `drift`, `no-verdict` (DEMO was not reached) or `broken` (the probe did not work), with the
   time, the commit, DEMO's version line and the git trees of the fixtures and of the probe's
   own code. The run is green for the first three and red for `broken`.
2. **Publishing passes a gate first** (`scripts/drift-gate.sh`): the newest verdict is a
   `match`, at most 8 days old, for the fixtures of the commit being published and reached by
   the probe code of that commit, and no issue labelled `sk-drift` is open. Nothing is
   published unless it passes.
3. **`no-verdict` is neither proof nor alarm, and it is the only thing passed over.** DEMO was
   not reached: no answer, a 5xx, or a first request (the version line) answered with 403, 429,
   a redirect or an HTML page. The gate passes such a run over; the last `match` keeps ageing
   and closes publishing by itself. A run that failed or was cancelled, a re-run, a run that
   left no verdict file, and a verdict `broken` are not passed over: they close the gate until
   a run works again, because a probe that cannot run cannot have noticed a drift. After the
   first answer of the service itself, a 403 or 429 to a single case is compared like any
   answer and is drift.
4. **One differing run is drift.** It closes publishing and opens or updates the one `sk-drift`
   issue at once. No second run is awaited. The gate is closed by the first differing run in
   any case, since the proof is gone; waiting would only decide when people are told, and a
   confirming run is either a retry against a shared service or a week away.
5. **A person closes the issue**, and with it reopens publishing. A later `match` is noted in
   the issue and does not close it.
6. **The verdict is an artifact of the run**, not a file on a branch. Writing an artifact needs
   no permission, so the job that calls DEMO has a read-only token; a branch would need
   `contents: write` there. Reading needs `actions: read`. The gate counts only runs of the
   workflow on `main` that its schedule or a person started, and only when the commit of the
   run is a commit of `main`.
7. **The task writes its outcome to a file.** Gradle ends a run that was aborted for want of an
   answer like one that passed, so the exit code cannot tell `match` from `no-verdict`. A probe
   that throws writes `broken`, and a run that leaves no file at all is turned into `broken` by
   the script that writes the verdict.
8. **The verdict names the probe's code.** A change to the list of cases, the comparison or the
   reduction can make a difference disappear, so a `match` reached by other code than the
   commit's proves nothing about the commit.
9. **A refusal is not a failure.** The gate ends in one of three ways: passed; refused (it
   worked, and the answer is no); failed (it could not work: GitHub did not answer, no token).
   On a push to `main` a refusal ends the publishing job green with "Nothing was published"
   and the reason, since a DEMO that changed is no defect of the commit; a failure ends it red.
   On a tag both end it red.
10. **DEMO is called only from this repository, on `main`, on the first attempt of a run.** A
    fork's schedule and "Re-run jobs" call nothing. A person with write access can start a run
    by hand as often as they choose; that is a decision each time and is not limited here.

*Instead of 3:* pass over every run without a readable verdict; then a probe that is broken for
weeks leaves the last `match` in force for up to 8 days and hides what it can no longer see.
*Instead of 4:* the two-run rule, kept in the workflow by comparing with the verdict before.
*Instead of the weekly schedule:* daily, with a proof valid for two days, at seven times the
requests. *Instead of 5:* close the issue on the next `match`.

## Consequences

- After a harvest nothing is published until a run has proved the new fixtures, and after a
  change to the probe's code nothing is published until a run has been made with it. A person
  starts one, or the next scheduled run does.
- A cancelled run, or a run somebody re-ran, closes publishing until the next run.
- If DEMO itself began to answer its version line with 403, 429, a redirect or HTML, every run
  would say `no-verdict` and no issue would open. Publishing closes on the ninth day, by age.
- One odd answer of DEMO closes publishing until somebody has looked. That is the price of 4,
  and it is paid in a person's minutes, not in a wrong mock.
- A week in which DEMO does not answer the runner closes publishing on the ninth day.
- If DEMO does not answer GitHub's runners at all, no verdict ever exists and nothing is ever
  published from there. That is not known yet.
- Artifacts are kept 30 days; the gate needs 8.

## Evidence

- The outcome file, also of a probe that throws: `SyncOutcomeSpec`.
- When a run ends without a verdict and when an answer is compared instead: `CaseRunnerSpec`,
  against a made-up service on the same machine.
- The verdict, every refusal of the gate, the difference between a refusal and a failure, and
  which runs count: `scripts/drift-test.sh`, against made-up verdicts and a stand-in for `gh`.
- A refused gate ends a candidate green and a tag red, a failed one ends both red:
  `scripts/publish-test.sh`.
- The script calls nothing in a fork, on a branch or on a re-run: `scripts/drift-test.sh`, the
  cases "demo-drift: …". The probe refuses on a CI machine without the script: `DemoGuardSpec`.
- Not shown: the workflow, the artifact, the issue, the gate against GitHub. None has run.
