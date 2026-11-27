# 0008 A stopped mock finishes its open requests for a bounded time, and the chart's grace period covers it

Status: proposed 2026-11-27

## Context

A status poll is a request that stays open: until its session completes or its `timeoutMs` runs
out, at most 120 seconds. A process that ends on the stop signal cuts every poll that is open at
that moment, and the caller sees a broken connection where the API has an answer for "not done
yet".

Whoever stops the mock gives it a fixed time and then kills it: Kubernetes
`terminationGracePeriodSeconds`, `docker stop --time`. A stop that waits for the longest
possible poll would need more than two minutes of it; a stop that waits for nothing needs none.

The chart runs one pod and replaces it by stopping it first
([0007](0007-the-chart-follows-the-mock.md)), so no other pod takes over while this one stops.

## Decision

1. **On the stop signal the mock stops listening and lets its open requests finish**
   (`http/GracefulStop`). Open connections stay; a poll is answered when its session completes
   or its `timeoutMs` runs out, as at any other time.
2. **The wait has a bound, `STOP_TIMEOUT_MS`, 20 seconds by default.** A session completes one
   second after it was created unless `COMPLETION_DELAY_MS` says otherwise, so the bound is
   reached only by a mock that was configured with long sessions.
3. **When the bound is reached, every poll that still waits is answered `RUNNING`**, the answer
   of a poll whose `timeoutMs` ran out. It is an answer of the API, written by the mock, and the
   caller's client handles it as it handles every `RUNNING`. Those answers get 2 seconds to be
   written; then the server stops and what is still open is cut.
4. **A request that arrives during the stop is refused by the mock itself**: 503 with the error
   body and `Connection: close`, written in front of the web framework (`http/OpenRequests`). It
   can only arrive on a connection that was open before the stop. It reaches no route, so no
   session is started that nobody could poll. The wait ends by closing the count of open
   requests at a moment when it is zero, so a request is either waited for or refused, never
   begun and cut. The status and the wording are the mock's own choice (README, "Known
   differences").
5. **The server's own graceful shutdown is not used.** It answers a request that arrives during
   the stop with an error page of its own
   ([0003](0003-no-framework-default-on-the-wire.md)), and it has no answer for a poll that
   outlasts its time limit: it cuts it.
6. **The chart sets the bound and guards the grace period.** `config.STOP_TIMEOUT_MS` is a value
   with the mock's default; `terminationGracePeriodSeconds` below the bound in seconds and 5
   more is refused when the chart is rendered. The default stays 30.
7. **No pause before the stop.** A `preStop` pause keeps a pod serving until the Service has
   stopped sending to it, so that another pod gets the traffic. There is no other pod.

The alternative to 3 was to cut what is left; it was not taken because an answer costs nothing.
The alternative to 4 was to serve such a request as at any other time; it was not taken because
the session it starts is gone seconds later. The alternative to 2 was a bound of 120 seconds,
the longest poll; it was not taken because every rollout of a mock with one open poll would then
wait for it.

## Consequences

- A caller that polls again after the `RUNNING` of a stopping mock gets 503 on the connection it
  has, or finds nobody listening, and after the next start an unknown session. Sessions are not kept: that is
  [0007](0007-the-chart-follows-the-mock.md), not this record.
- A stop takes as long as the longest open request, at most the bound and 2 seconds. With no
  request open it is immediate.
- The default of `STOP_TIMEOUT_MS` stands in three places: `MockConfig`, the chart's
  `values.yaml`, and the chart's guard for the case that the key is removed. A gate compares
  them.
- `/health` is not answered once the mock has stopped listening. A probe sees a refused
  connection, or 503 on a connection it kept, which is what a stopping pod should show.
- A request that arrives after the count was closed is answered 503 as well, but nothing waits
  for that answer: the server may stop before it is written. A request sent on an idle
  connection at the moment its server closes it is lost with every server.

## Evidence

- The stop: `GracefulStopSpec`, "a status poll that is open at the stop is answered when its
  session completes", "a status poll that outlasts the stop timeout is answered RUNNING when
  that time is up", "no new connection is accepted while open requests finish, and none after", "a
  request that arrives on an open connection during the stop is answered 503 and starts no
  session", "a request that arrives when the stop has finished waiting is refused as well", "a
  mock without an open request stops at once".
- The signal: `JarStopSpec`, "the jar answers an open status poll after SIGTERM and then ends".
  The jar of the build runs as a process, as the image starts it, and ends with the signal's
  exit code after the poll was answered.
- The answer of a poll whose time ran out: fixture `long-poll-bounds`.
- The guard: suite `deployment`, "refuses a termination grace period that does not cover the
  stop timeout", "refuses a stop timeout the termination grace period does not cover", "holds
  the grace period against the mock's own stop timeout when the key is removed".
- The three places agree: `scripts/chart.sh`, "the grace period's guard has the mock's stop
  timeout"; the variable and its default: "the chart's environment is the mock's".
- Not shown: the stop of a container or of a pod on a cluster. `scripts/e2e.sh` replaces the pod twice and has no
  open poll at that moment.
