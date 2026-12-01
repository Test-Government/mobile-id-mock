# 0003 Nothing on the wire is a framework's default

Status: accepted 2026-11-27

## Context

The mock is built on a web framework and a JSON library, and each has defaults that reach the
caller: `null` members, member order by field declaration, a 404 page, an `Allow` header on a 405,
compression when the caller accepts it, the spelling of a charset. DEMO has its own, different
ones. A relying party's client meets the bytes, not the intention, and a default changes with a
library upgrade without any line of the mock changing.

## Decision

Every byte and every header of an answer is written on purpose and held by a test.

- **Serialisation is explicit.** `http/Answers` writes each JSON answer member by member: which
  members, in which order, when one is absent. No member is `null`, there is no whitespace. The
  application's JSON mapper (`http/RequestJson`) reads request bodies and cannot write.
- **The header set is DEMO's**: `Date`, `Content-Type`, `Content-Length`, and nothing else, except
  as follows.
- **`Connection: close` on a 400**, and on no other status: the connection is closed after it.
- **No `Allow` on a 405.**
- **`/version` is `text/plain;charset=UTF-8`**, the charset in upper case, set underneath the
  servlet layer because that layer rewrites it in lower case.
- **No compression**, whatever the caller accepts.
- **No answer is the framework's own**: a path that is no route, a method a route does not have, a
  body that cannot be read or is too large, and a failure inside the mock all get the error body
  `{error, time, traceId}`.

## Consequences

- A new answer is a new method in `http/Answers` and its bytes in `WireFormatSpec`; a record
  handed to a serialiser does not compile into an answer.
- An upgrade of the framework or the server that changes a default fails `WireFormatSpec` or the
  replay, and does not reach a consumer.
- The content type of `/version` depends on the server underneath (Jetty). On another server the
  lower-case form goes out and `WireFormatSpec` fails.
- What the HTTP server refuses before the application sees the request is still the server's
  own answer (`README.md`, "Known differences").

## Evidence

- Member order, absent members, no whitespace: every fixture's `body`.
- Header set: every fixture's `headers`; DEMO sent no header beyond the four named above.
- `Connection: close` after each 400 and after no 200, 401, 404 or 405: the `error-*` fixtures
  with status 400 against all others.
- No `Allow`: fixture `error-certificate-method-not-allowed`.
- Content type of the version: fixture `version`. The answer itself: `MID-API §3.4`.
- The bytes and header names of each answer of the mock: `WireFormatSpec`.
