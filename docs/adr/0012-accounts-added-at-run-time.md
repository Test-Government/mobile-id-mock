# 0012 Accounts can be added and replaced at run time over an admin API; a reset sets the built-in ones back

Status: proposed 2026-12-14; in part replaced by
[0013](0013-accounts-from-a-file-at-start.md): a mock can start with accounts from a file, which
a restart does not lose, and a reset goes back to what the mock started with. The rest stands.
[0014](0014-an-added-account-names-its-ca.md) adds a member to an account, the CA of its
certificates, and replaces nothing here.

## Context

The mock has 22 accounts, eleven per country, each with one fixed outcome
([0001](0001-own-test-accounts.md)). They are built in the constructor of `outcome/TestAccounts`
and nothing changes them afterwards. Until this record there was no way to add users.

That is too few, or the wrong ones, in three cases:

- **A suite that has its numbers already.** Tests written for DEMO have to be given the mock's
  numbers (0001, "Consequences"). The mock cannot carry any other number: it would be SK's, or
  somebody's.
- **More users of one kind.** Four accounts per country end as `OK`. A suite that needs a fifth
  signer, or twenty users for a load test, has none.
- **Another name.** Every certificate is issued to the same person (`TestAccounts.GIVEN_NAME`,
  `SURNAME`). A relying party that wants to see how it handles a name cannot get one.

[smart-id-mock](https://github.com/Test-Government/smart-id-mock) has an admin API for this
(`http/AdminRoutes` there): `PUT`, `GET` and `DELETE` of `/admin/accounts/{identifier}`, with the
account's identifier in the path, and nobody is asked for a credential. Somebody who uses both
mocks is served by one shape for both, and a built-in account can be changed there. Two things
differ here:

- An account is a pair, identity number and phone number, not one identifier.
- The mock's log has no phone or identity number of the requests `LoggingSpec` sends. The access
  log prints the route of a request, which holds no number, but for a request that matched no
  route it prints the path (`Application`, `requestLogger`). That is so today for any path
  somebody writes a number into; with accounts named in a path, a mistyped admin request is such
  a path, and so is one with a method the path does not have.

## Decision

1. **Accounts are added over routes under `/admin`** (`http/AdminRoutes`), outside `/mid-api`, like `/health` and
   `/metrics`, and shaped as in smart-id-mock:

   | Method and path | What it does |
   | --- | --- |
   | `GET /admin/accounts` | Lists every account, built-in and added, as it is now: label, identity number, phone number, end result, name, and whether it is built in |
   | `GET /admin/accounts/{nationalIdentityNumber}/{phoneNumber}` | Answers that account, built-in or added, as the list has it; 404 with the error body when there is none |
   | `PUT /admin/accounts/{nationalIdentityNumber}/{phoneNumber}` | Adds that account, or replaces the account that has the pair, built-in or added. Answers the account as the list has it |
   | `DELETE /admin/accounts/{nationalIdentityNumber}/{phoneNumber}` | Removes that added account and answers it, or sets that built-in account back to what it was built as and answers that; 404 with the error body when there is none |
   | `POST /admin/accounts/reset` | Removes every added account, sets every built-in one back and answers the list that is left |

   The body of `PUT` is `{endResult, givenName, surname}`. `endResult` is one of the session
   results the mock has (`outcome/EndResult`). The two names are optional; one that is absent or
   blank is the name the built-in accounts were built with. A name is kept without the white
   space around it, and one with a control character is refused with 400.
2. **The pair is the path: the identity number first, then the phone number.** The `+` of a phone
   number is read as written and as `%2B`.
3. **A built-in account can be given another result and cannot be removed.** A `PUT` that names
   the pair of one changes its result; it keeps its label, its place in the list and its name
   and stays built in. A `PUT` that gives it another name is refused with 400: the PKI would
   issue its certificate under that name and keep it, and no reset of the mock would take it
   back. A `DELETE` sets the account back to what it was built as, and so does `reset`: the 22
   pairs are accounts of every running mock. The table of `README.md`, "Accounts and outcomes",
   is true of a mock that was just started or reset.
4. **A pair is checked as the API checks it** (`http/RequestValidation`): 11 digits, `+` and 8 to
   30 digits, no check digit. A pair the API would refuse cannot be an account, and a pair it
   accepts can. An `endResult` that is none of the mock's, and a body that cannot be read, are
   400 as well.
5. **An added account behaves as a built-in one with the same result.** The certificate request
   answers `OK` unless its result is `NOT_MID_CLIENT`; a session ends with its result; the
   country of its certificate follows the calling code. A session is decided when it is created,
   so adding, replacing or removing an account changes no session that exists.
6. **An added account has a label of the mock's making**, `A` and a number that counts up for the
   life of the process, with the country: `A7 EE`. The log says `account A7 EE` where it says
   `account 07 EE` for a built-in one. The caller does not choose the label.
7. **Added accounts, and the result a built-in one was given, are in the memory of the
   process** and are gone with it, like the sessions.
   A suite adds its accounts at its start; `PUT` gives the same result however often it is sent.
   Their number has no bound.
8. **Always on, no setting, no credential**, like the rest of the mock. The request does not
   name a relying party.
9. **The answers are written as every other** ([0003](0003-no-framework-default-on-the-wire.md)):
   member by member in `http/Answers`, an error as `{error, time, traceId}`, the connection
   closed after a 400. The routes are in the generated OpenAPI document.

Not part of this: a page that shows the accounts, a route that shows a session, and accounts
read from a file or a variable at start-up.

Alternatives that were not taken:

- **To 2, the pair in the body of every request**, with a `POST` to remove and no `GET` of one
  account, so that no number is ever in a path. Not taken because it gives up the shape the
  other mock has, and all it keeps out of the mock's log is a mistyped path.
- **To 2, an unmatched request logged without its path**, so that a mistyped admin path puts no
  number in the log. Not taken because the path of a 404 is what somebody who debugs against a
  mock looks for, and nothing asks for a log without it.
- **To 3, a built-in account that nothing changes**, a `PUT` or `DELETE` of one refused with 400,
  so that the table of `README.md` is true of every running mock. Not taken because smart-id-mock
  lets one be changed, because a caller of a shared mock can undo what another added in any
  case, and because `reset` brings the table back.
- **To 3, a `DELETE` that removes a built-in account** until the next reset. Not taken because
  a `PUT` with `NOT_MID_CLIENT` gives nearly the same, and a caller then has one way to undo its
  change to one account without resetting everybody's.
- **To 4, only pairs of the mock's own form** (a national number that starts with 0, a birth date
  in 1900). Not taken because the first case of the context is a suite that has other numbers.
- **To 7, a fixed bound on added accounts**, as the session store has one. Not taken because
  sessions are made by every client that uses the API and accounts only by somebody who calls
  the admin routes on purpose, because an account is a few short strings, and because
  smart-id-mock has none.
- **To 7, accounts from the configuration**, which would survive a restart. Not taken because a
  deployment's values file would then hold phone and identity numbers, and because a second way
  to the same end can be added when somebody needs it.
- **To 8, a variable that switches the routes on.** Not taken because the mock has no credential
  anywhere and is not meant to be reachable by anyone it does not trust; a switch that is off by
  default would also make every example of the routes conditional. It is the cheapest point to
  decide otherwise: one variable in `MockConfig`, one key in the chart.

## Consequences

- **The repository still holds no number of SK's and none of a person.** What a deployment adds
  is in the memory of its mock and in no file here. Tests, examples and documents of the routes
  use pairs made by the mock's own rule with a number above 11.
- **The mock cannot tell whose number it is given.** Whoever adds a pair answers for it. The
  mock returns it in the answers under `/admin/accounts` and in a certificate from the test PKI.
- **A mistyped admin path puts its pair in the mock's log, and so does a method an account's
  path does not have**, a `POST` to it for one: a request that matched no route is logged with
  its path. A request that matched is logged with its route, and a session with the label of
  its account, as today.
- **A failure of the PKI is logged with its status and without what the PKI said.** Its answer
  to a request that carried an identity number and a name may repeat either, and until this
  record only the mock's own numbers reached it. The reason of a refusal is in the PKI's log.
- **Whatever stands in front of the mock sees the pair in the path** and may log it: an ingress,
  a proxy, a client's own trace. That is outside the mock; where it matters, it is the
  deployment's to settle.
- **Whoever can reach the mock can add accounts until its memory is full**, and can have the PKI
  issue a leaf for each one it then uses. The mock is not meant to be reachable by anyone who
  would.
- **The name of an added account is used only when the PKI issues its leaf.** The mock fetches
  first and issues only what the PKI lacks ([0004](0004-certificates-from-the-test-pki.md)): an
  identity the PKI holds keeps the certificate and the name it has. A leaf the mock has loaded is
  kept for the life of the process, so replacing an account with another name, or removing it
  and adding it again, does not change its certificate.
- **The first `OK` use of an added account waits for the PKI**, as the first use of a built-in
  one does, and fails with 500 when there is no PKI. Adding an account asks the PKI nothing.
- **Anyone who can reach the mock can remove what another added, and change what a built-in
  account does for everybody.** Two suites on one mock that both call `reset` undo each other,
  and one that makes account 01 time out makes it so for the other. Adding pairs of one's own
  and removing them is the considerate way; a mock per suite is the safe one.
- **What a built-in account does is no longer known from `README.md` alone.** Somebody who reads
  a failing test asks `GET /admin/accounts`, or the log, where every `PUT`, `DELETE` and `reset`
  has a line.
- **A restart loses the added accounts.** A session of a pair that was an account then ends as
  `NOT_MID_CLIENT`, the answer for a pair nobody knows, and not as an error. A suite that adds
  its accounts once and runs for hours sees that after a rollout.
- **The two mocks' admin routes have one shape and not one path**: two path segments here and
  one there.
- 0001 stands: the built-in accounts, their rule and the outcomes they are built with do not
  change. Its
  consequence that a suite written for DEMO's numbers has to be given the mock's no longer
  holds without exception.
- `README.md` describes the routes under "Adding accounts" and has an entry for them under
  "Known differences" ([0005](0005-own-choices-are-listed.md)): DEMO has nothing at `/admin`,
  and every answer there and the wording of each refusal are the mock's own.
- No variable is added, so the chart's values do not change. Its README says that added
  accounts are gone with the pod.

## Evidence

- The 22 accounts and their rule: `TestAccountsSpec`, "account #number is #phone / #code in
  #country and ends as #result".
- What a pair that is no account is answered today: fixtures `certificate-mismatched-pair`,
  `signature-mismatched-pair`; `WireFormatSpec`, "a session of a pair that is not an account
  ends as NOT_MID_CLIENT".
- The form of a pair the API accepts: `RequestValidation`, with DEMO's messages in the fixtures
  `error-*`.
- What the log says of an account: `LoggingSpec`, "a session is logged by account number, a pair
  that is no account as that, and no number of either" and "an added account and a changed
  built-in one are logged by label, and no number of them where their routes matched". A
  request that matched no route: "a request for an account that matched no route is logged with
  its path: a mistyped path and a method the route does not have".
- What a failure of the PKI says: `EidTestPkiCertificateProviderSpec`, "an answer of the PKI
  that is neither a leaf nor 404 is a failure with its status and nothing of what it said".
- The routes and the bytes of their answers: `AdminAccountsSpec`, "an added account is answered
  with a label of the mock's making, the names of the built-in accounts and builtIn false", "the
  list is the 22 built-in accounts and then the added ones in the order of adding", "DELETE
  removes an added account and answers it; after that the pair is nobody's", "reset removes
  every added account and answers the list of the built-in ones".
- The pair in the path: `AdminAccountsSpec`, "a pair the API would refuse is refused with the
  API's message", "the + of the phone number is read as written and as %2B".
- A built-in account given another result and set back: `AdminAccountsSpec`, "PUT of the pair
  of a built-in account gives it another result: it keeps its label, place and name and stays
  built in", "the name of a built-in account is not changed", "DELETE sets a built-in
  account back to what it was built as and answers it, changed or not", "reset sets every
  built-in account back to what it was built as".
- An added account in the API: `AdminAccountsSpec`, "a session and a certificate request of an
  added account are those of a built-in one", "the certificate of an added account is asked for
  under its name and the country of its calling code", "PUT of the pair of an added account
  replaces it and keeps its label; a session that exists is not changed".
- Fetch first, issue once, a leaf kept for the life of the process:
  `EidTestPkiCertificateProviderSpec`.
- The bound the session store has, and its reason: `InMemorySessionStore.MAX_SESSIONS`.
- Not shown: an added account with a PKI. The specs use the tests' own certificates. Whether
  ee-eid-test-pki issues a leaf for every identity number of 11 digits, and for every name, has
  not been tried (`README.md`, "Known gaps"). `scripts/e2e.sh` adds no account.
