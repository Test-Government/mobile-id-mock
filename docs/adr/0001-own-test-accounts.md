# 0001 The mock has its own test accounts, not DEMO's users

Status: proposed 2026-11-27; in part replaced by
[0012](0012-accounts-added-at-run-time.md): an account's outcome is fixed only as it is built,
a suite written for DEMO's numbers can add them instead of being given the mock's, and a request
that matched no route can put a number in the log. The rest stands.

## Context

SK publishes test phone numbers and identity numbers for its DEMO service, each provoking one
outcome. A mock could accept the same pairs, and a test written for DEMO would then run against
the mock unchanged.

Against it: the list is SK's to change, and a copy in the mock is wrong from the day it does; and
those pairs have the form of real people's numbers, so a public repository that carries them in
code, logs, examples and fixtures spreads data that is not ours.

## Decision

The mock's users are its own (`outcome/TestAccounts`): eleven accounts per country, Estonia and
Lithuania, by one rule. The phone number has a national number starting with 0, which neither
country's numbering plan gives a subscriber; the identity number is well formed, with a correct
check digit, for a man born on 1 January 1900. Each account has one fixed outcome, and together
they cover every session result the fixtures hold.

SK's test numbers are in one place, `demo/Persona`: the list that says which of SK's users
provokes a case on DEMO and which of the mock's accounts stands for it in the replay. Only the
`demoSync` task sends them anywhere, and only to DEMO.

## Consequences

- A test suite written against DEMO's numbers has to be given the mock's numbers. `README.md`,
  "Accounts and outcomes", is the table to configure from.
- The log names an account by its number and country and never prints a phone or identity number.
- The variety of DEMO's users (three certificate chains, EC and RSA keys) is not an account
  property of the mock: see `README.md`, "Known gaps".
- A pair that is not an account is answered as DEMO answers a pair it does not know.

## Evidence

- Outcomes per kind of user: fixtures `signature-ok-eidq2021e-sha256`, `signature-not-mid-client`,
  `signature-delivery-error`, `signature-user-cancelled`, `signature-signature-hash-mismatch`,
  `signature-sim-error`, `signature-phone-absent`, `signature-timeout`.
- A pair that is nobody: fixtures `certificate-mismatched-pair`, `signature-mismatched-pair`.
- The rule and the check digit: `TestAccountsSpec`.
- No number of SK's in a fixture: `Hygiene`, asked of every fixture by `DemoFixtureSpec`.
