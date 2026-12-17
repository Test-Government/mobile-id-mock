# 0014 An added account can name the CA of the PKI that issues its certificates

Status: proposed 2026-12-16

## Context

The mock asks ee-eid-test-pki for every certificate under one issuing CA, the one `PKI_CA` names
([0004](0004-certificates-from-the-test-pki.md)). DEMO does not: its users have certificates of
several chains, which the fixtures show (`certificate-ok-eidq2021e`, `certificate-ok-eidsk2016`,
`certificate-ok-esteidsk2015`), and a relying party has to work with each of them. The mock's
README lists that as a gap ("One profile per leaf type").

The test PKI has a second Mobile-ID chain next to the one the mock uses: `community-eidsk2016`
under `community-eeccrca`, the issuer before `EID-Q 2021E`. A mock that can
use one chain at a time needs a second mock for the second chain, with its own address, accounts
and sessions, and a test that wants a user of each has to talk to two services.

Accounts can be added over the admin routes ([0012](0012-accounts-added-at-run-time.md)) and
from a file ([0013](0013-accounts-from-a-file-at-start.md)), and an added account already carries
what its certificates are issued with: the name.

## Decision

1. **An added account can name its CA**: the member `ca` of a `PUT` and of an entry of the
   accounts file, the PKI's own name for the issuing CA. It is optional. An account without one
   has its certificates from the CA of `PKI_CA`, as every account had.
2. **Both certificates of the account come from that CA**, the signing and the authentication
   one. There is no CA per leaf type.
3. **The name is held to a form and to nothing else**: letters, digits, `.`, `_` and `-`, which
   is what the chart holds `pki.ca` to, kept without the white space around it, and neither `.`
   nor `..`. The name goes into the path of a request to the PKI, and the form keeps it a path
   segment that names nothing but itself. The mock does not ask the PKI whether it has that CA
   when the account is set.
4. **A CA the PKI lacks fails where a missing `PKI_CA` fails**: whatever needs the account's
   certificate is HTTP 500 with the fixed body, and the log names the CA (0004). An account
   whose session ends otherwise needs no certificate for it.
5. **A built-in account has no `ca`**, and a `PUT` or an entry that gives one any is refused,
   as one that gives it another name is (0012, point 3).
6. **An account is answered with `ca` only when it names one**, before `builtIn`. The answer of
   every account that names none is byte for byte what it was.
7. **A `PUT` replaces the account, its CA included**: without `ca`, an account that had one has
   none. That is how the names behave.
8. **The provider keeps a leaf per CA** (`pki/EidTestPkiCertificateProvider`): the CA is part of
   the identity it fetches, issues, locks and keeps by. The same identity number under two CAs
   is two leaves, and the PKI keeps them apart as well, under `/cas/<name>/leaves`.
9. **No new setting.** The mock has no list of CAs, and the chart no key for one: `PKI_CA` and
   `pki.ca` stay what they were, the CA of every account that names none.

Alternatives that were not taken:

- **To 1, a mock per chain.** Nothing to build. Not taken for the reason of the context: two
  addresses, two sets of accounts, and no test with a user of each.
- **To 1, the chain by a rule of the number**, as the built-in accounts get their result from
  theirs. Not taken because the built-in table would have to grow by a chain for every result,
  and the PKI's CAs are a deployment's, with names the mock cannot know.
- **To 3, a list of the CAs the mock accepts, as a setting**, so that a misspelt name is a 400
  at the `PUT`. Not taken because it is a second place to keep in step with the PKI, and the
  mistake is found at the first `OK` flow with a line in the log that names the CA.
- **To 3, asking the PKI at the `PUT`.** The same 400, without a list. Not taken because the
  admin routes would then need the PKI, which nothing else about an account does, and the
  accounts file would stop a mock from starting while the PKI is down.
- **To 5, a built-in account that can be given a CA.** Not taken because the built-in accounts
  are what `README.md` says they are on every mock, and a certificate issued for one under
  another CA stays in the PKI after a reset.
- **To 6, `ca` in every answer**, with the configured CA for an account that names none. A
  stable shape. Not taken because a saved list is a file (0013): every account of it would then
  carry the CA of the mock it was saved from, the built-in ones too, which point 5 refuses.

## Consequences

- **One mock serves users of several chains**, as DEMO does, if the PKI has the CAs.
- **Whoever names a CA answers for it being there**: the mock finds out at the first
  certificate. A deployment that changes the PKI's CAs can break accounts of a file that names
  them, and the mock still starts.
- **What a certificate looks like is the PKI's for that CA**: the key, the subject, the
  extensions. The mock passes the account's name and country and has nothing else to say.
- **A relying party needs the chain of every CA its accounts use.** That is set where the
  certificate is validated, not here.
- **The name of the CA is in the log** when a request to the PKI under it fails, as `PKI_CA`
  is. It is no number and no name of a person.
- **A leaf under a CA an account no longer names stays in the PKI**, like every leaf: the mock
  removes nothing there.
- **The interface of the provider has the CA** (`CertificateProvider.forIdentity`), with
  `null` for the provider's own. A provider of a caller's own has to take it.
- 0004 stands but for one point: the issuing CA is `PKI_CA` only for an account that names
  none.
- `README.md` describes the member under "Adding accounts" and "Accounts from a file", names it
  under "Known differences" ([0005](0005-own-choices-are-listed.md)) and says under "Known
  gaps" what has not been tried.

## Evidence

- DEMO's users have certificates of several chains: fixtures `certificate-ok-eidq2021e`,
  `certificate-ok-eidsk2016`, `certificate-ok-esteidsk2015`.
- The member in the answer, and the certificates asked for under it: `AdminAccountsSpec`, "an
  account that names a CA is answered with it, and its certificates are asked for under that
  CA: the signing and the authentication one".
- An account without one is as before: `AdminAccountsSpec`, "an added account is answered with
  a label of the mock's making, the names of the built-in accounts and builtIn false", "the
  certificate of an added account is asked for under its name and the country of its calling
  code".
- Replacing, and a blank value: `AdminAccountsSpec`, "an account that is replaced without a CA
  has none, and a blank one is none".
- The refusals: `AdminAccountsSpec`, "a CA whose name the PKI could not have is refused, and so
  is any CA for a built-in account", "a CA that is not a string is a body that cannot be read".
- In the file: `AccountsFileSpec`, "the accounts of the file are added accounts with the labels
  A1, A2 in the order of the file, listed after the built-in ones", "the list a running mock
  answers is a file another one starts with, and has the same list", and the rows of "the mock
  does not start with a file it cannot use, and says which entry and why without a number of
  it" that have a `ca`.
- A leaf per CA, and a CA the PKI lacks: `EidTestPkiCertificateProviderSpec`, "the same code is
  another identity under another CA: a leaf of each, issued and kept apart", "a CA a caller
  names that the PKI does not have is refused by its name, and the provider's own still
  issues". The PKI of that spec is a stand-in for its management API.
- Not shown: a leaf of a second CA from ee-eid-test-pki. No PKI with a second Mobile-ID chain
  was asked by the mock, in the build or on a cluster; `scripts/e2e.sh` runs its `OK` flows
  under `PKI_CA`, and `CertificateProfileSpec` compares a PKI leaf with DEMO's profiles of one
  chain (`README.md`, "Known gaps"). That the PKI serves a second Mobile-ID CA by the routes
  and the PKCS#12 password of the first is taken from how it serves the first.
