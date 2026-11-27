# 0010 Nothing is published without a fresh match with DEMO, and one differing run is drift

Status: proposed 2026-11-27

## Context

The build holds the mock to the fixtures. The fixtures are what SK's DEMO service answered on
the day of the harvest, and DEMO changes without notice. A mock published after such a change
is wrong while every check is green.

DEMO is a shared service. It is asked rarely, a few requests at a time, never in parallel and
never again because an answer was unwelcome.

An earlier plan said: report drift when two runs in a row agree, so that one odd answer of a
shared service does not raise an alarm. The code fails on one differing run.

## Decision

1. **A scheduled workflow compares DEMO with the fixtures weekly** and keeps a verdict: `match`,
   `drift` or `no-verdict` (DEMO did not answer or answered 5xx), with the time, the commit,
   the git tree of the fixtures and DEMO's version line. The run is green for each of them.
2. **Publishing passes a gate first** (`scripts/drift-gate.sh`): the newest verdict is a
   `match`, at most 8 days old, for the fixtures of the commit being published, and no issue
   labelled `sk-drift` is open. Whatever the gate cannot establish is a refusal.
3. **`no-verdict` is neither proof nor alarm.** The gate passes such a run over; the last
   `match` keeps ageing and closes publishing by itself.
4. **One differing run is drift.** It closes publishing and opens or updates the one `sk-drift`
   issue at once. No second run is awaited. The gate is closed by the first differing run in
   any case, since the proof is gone; waiting would only decide when people are told, and a
   confirming run is either a retry against a shared service or a week away.
5. **A person closes the issue**, and with it reopens publishing. A later `match` is noted in
   the issue and does not close it.
6. **The verdict is an artifact of the run**, not a file on a branch. Writing an artifact needs
   no permission, so the job that calls DEMO has a read-only token; a branch would need
   `contents: write` there. Reading needs `actions: read`. The gate counts only runs of the
   workflow on `main` that its schedule or a person started.
7. **The task writes its outcome to a file.** Gradle ends a run that was aborted for want of an
   answer like one that passed, so the exit code cannot tell `match` from `no-verdict`.

*Instead of 4:* the two-run rule, kept in the workflow by comparing with the verdict before.
*Instead of the weekly schedule:* daily, with a proof valid for two days, at seven times the
requests. *Instead of 5:* close the issue on the next `match`.

## Consequences

- After a harvest nothing is published until a run has proved the new fixtures. A person
  starts one.
- One odd answer of DEMO closes publishing until somebody has looked. That is the price of 4,
  and it is paid in a person's minutes, not in a wrong mock.
- A week in which DEMO does not answer the runner closes publishing on the ninth day.
- If DEMO does not answer GitHub's runners at all, no verdict ever exists and nothing is ever
  published from there. That is not known yet.
- Artifacts are kept 30 days; the gate needs 8.

## Evidence

- The outcome file: `SyncOutcomeSpec`.
- The verdict and every refusal of the gate: `scripts/drift-test.sh`.
- A service that does not answer aborts the probe without a verdict: `demo/CaseRunner`,
  `Unavailable`.
- Not shown: the workflow, the artifact, the issue, the gate against GitHub. None has run.
