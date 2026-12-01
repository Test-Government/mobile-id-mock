# 0002 A fixture holds the raw answer with placeholders, certificate profiles and signature facts

Status: proposed 2026-11-27

## Context

SK publishes no machine-readable specification of the API, so what DEMO answers is part of the
contract, and the build needs those answers without calling DEMO. An answer recorded as it came
would put SK's test users, their certificates and their signatures into a public repository. An
answer parsed and stored as JSON values would lose what a client's parser may depend on: member
order, absent members, whitespace, escaping, and the headers.

## Decision

A fixture (`src/test/resources/demo/<case>.json`) keeps the text of the bytes DEMO sent, and in
that text every value that belongs to the user or to the moment is replaced by a placeholder of a
known form (`demo/Template`): phone and identity number, session id, time, trace id, certificate,
signature. Nothing around a placeholder is touched.

What a certificate and a signature say about the service, and not about the person, is kept next
to the answer as facts:

- a certificate as its profile (`demo/CertificateProfile`): names by attribute type, order and
  string type with the person's values as placeholders, the kind of key, the signature algorithm,
  the length of validity, the extensions in order with criticality; serial number and key
  identifiers as their length;
- a signature as its length and the scheme under which it verified against the certificate.

Header names are all kept; a value is kept only where it describes the answer.

Only the harvest writes fixtures. Before it writes, `demo/Hygiene` reads every reduced answer for
what must not be there, and one finding stops the whole harvest without a file written.

## Consequences

- The replay compares bytes: status, body, and `Content-Type`, `Connection` and `Allow`
  (`demo/Comparison`). A difference in order, absence or escaping fails the build.
- The same reduction and comparison run against DEMO in `demoSync`, so the fixtures and the check
  for drift cannot disagree about what "the same answer" means.
- The mock's certificates cannot be compared with DEMO's byte for byte, only profile with profile,
  and without what belongs to the issuing CA.
- A fixture cannot be written or corrected by hand: a new case is a new entry in `demo/DemoCase`
  and a harvest, which is a person's decision.
- `Content-Length` and `Date` are not compared: they follow from values that are placeholders.

## Evidence

- The form: any fixture; `certificate-ok-eidq2021e` for a certificate profile,
  `signature-ok-eidq2021e-sha256` for signature facts.
- Reduction, comparison and refusal: `ComparisonSpec`, `DemoFixtureSpec` ("a harvest whose
  reduced answers still hold … writes nothing at all").
- Profiles hold nothing of the person: `CertificateProfileSpec`.
