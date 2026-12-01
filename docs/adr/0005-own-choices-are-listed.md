# 0005 Where DEMO's answer is not known, the mock's choice is listed in the README

Status: accepted 2026-11-27

## Context

The fixtures hold DEMO's answer to a finite list of requests (`demo/DemoCase`). The mock has to
answer every request: any path, any method, any body. For some of those nobody has asked DEMO, for
some DEMO does not always answer the same, and for some only SK's document says what should
happen. Asking DEMO about each is not free: it is a shared service, and every case is a request
sent to it on every check for drift.

A mock that fills such gaps silently looks as if DEMO had been observed doing the same.

## Decision

An answer that no fixture holds is the mock's own choice, and every such choice is one entry
under "Known differences" in `README.md`: what the mock does, and what is known of DEMO, if
anything. What the mock lacks or cannot show yet is under "Known gaps". Those two lists are the
only place: a decision record or a comment points there and does not repeat them.

Where a choice follows SK's document and not a fixture, the code names the section.

A choice leaves the list when a fixture holds DEMO's answer: a case is added to `demo/DemoCase`,
harvested by a person's decision, and the mock is changed to answer as the fixture says.

## Consequences

- A consumer can tell an observed answer from an assumed one without reading the code.
- A change that adds or alters behaviour without a fixture adds or alters a list entry in the same
  commit; a review that finds neither a fixture name nor a list entry has found a defect.
- The list grows with every edge the mock handles. That is its purpose.
- Nothing checks the mock against SK's document. Where they disagree and no fixture decides, the
  document is cited and the entry says what is not known.

## Evidence

- The cases DEMO was asked: `demo/DemoCase`, one fixture each (`DemoFixtureSpec`, "every case has a
  fixture and every fixture a case").
- A choice that follows the document: the upper bound of `timeoutMs`, `MID-API §3.3.4`, with the
  lower bound and the default measured in fixture `long-poll-bounds`.
- An answer DEMO does not always give the same: fixture `error-certificate-empty-body`.
- The mock's own answers held as bytes: `WireFormatSpec`.
