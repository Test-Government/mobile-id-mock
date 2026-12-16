# 0013 A mock can start with accounts from a file, and a reset goes back to them

Status: proposed 2026-12-16

## Context

Accounts can be added over the admin routes ([0012](0012-accounts-added-at-run-time.md)). They
are in the memory of the process: a restart loses them, and a session of a pair that was an
account then ends as `NOT_MID_CLIENT` and not as an error (0012, "Consequences").

That is no trouble for a mock that is started for one test run, which adds its accounts at its
start. It is for a mock that is deployed once and used by several suites for weeks:

- **After a rollout nobody adds the accounts again.** No suite is running at that moment, and
  the next one that runs fails for a reason that is far from its cause.
- **A reset empties it.** A suite that resets when it is done removes what every other suite
  relies on, until somebody adds it again.
- **The accounts belong to the deployment, not to a suite.** A suite written for numbers it
  has already expects them to be there, as they are on DEMO.

0012 left accounts read at start-up out and named its reason for not taking them from the
configuration: a deployment's values file would hold phone and identity numbers, and the chart
is not to carry anything of a deployment (`AGENTS.md`, "The chart").

## Decision

1. **`ACCOUNTS_FILE` names a file of accounts the mock sets before it listens**
   (`AccountsFile`). Empty, the default, means no file, and the mock is as 0012 left it. The
   variable holds a path and never the accounts themselves.
2. **The file has the shape `GET /admin/accounts` answers**: `{"accounts":[…]}`, each entry
   with `nationalIdentityNumber`, `phoneNumber`, `endResult` and, optionally, `givenName` and
   `surname`. Members the mock does not read are ignored, `label` and `builtIn` among them, so
   the list of a running mock is a file the next one starts with. A byte order mark in front of
   the text is passed over: editors write one unasked.
3. **An entry is held to what a `PUT` of that account is held to** (`AdminRoutes.checked`, one
   method for both): the form of the pair, an `endResult` of the mock's, a name without control
   characters. An entry for the pair of a built-in account gives it the entry's result and has
   the built-in name or none.
4. **A file the mock cannot use stops it.** It does not start when the value is no path, the
   file cannot be read, is not JSON of that shape, has anything after the object, has an entry a
   `PUT` would refuse, or names one pair twice. It ends with exit code 1 and one line in the
   log. No account of such a file is set. Text after the object is refused and not passed over,
   as a request body's is: two lists in one file would otherwise start a mock with the first.
5. **The reason names an entry by its position** and holds no number and no name of the file:
   it goes to the log, which has none ([0001](0001-own-test-accounts.md)). What the JSON parser
   says of a text it cannot read quotes that text, so it is not passed on.
6. **The accounts of the file are added accounts**: `builtIn` is false, and their labels are
   `A1`, `A2` and so on in the order of the file, the same at every start. An account added over
   the routes goes on counting.
7. **They can be replaced and removed over the routes**, like any added account, until the
   next reset or restart.
8. **A reset goes back to what the mock started with**: the built-in accounts and the file's,
   each as the file has it, under the labels they had then. Without a file that is what 0012
   decided, the built-in accounts as they were built. `DELETE` of a built-in account still sets
   it back to what it was built as, whatever the file says.
9. **The file is read once.** Nothing watches it.
10. **The chart has the variable as `config.ACCOUNTS_FILE` and nothing else for it**
    ([0007](0007-the-chart-follows-the-mock.md)). It renders no ConfigMap and mounts no file of
    its own: the deployment mounts one with `extraVolumes` and `extraVolumeMounts`. The schema
    holds the value to an absolute path without white space, or none.

Alternatives that were not taken:

- **To 1, the accounts themselves in a variable.** No mount would be needed. Not taken because
  the numbers would then be in a values file, which is what 0012 turned down.
- **To 2, YAML or CSV**, easier to write by hand. Not taken because it is a second format to
  read and a saved list would no longer be a file.
- **To 4, a bad entry skipped with a warning.** The mock would come up. Not taken because a
  mock with some of its accounts fails tests later and elsewhere, and the pod that does not
  become ready is found at once.
- **To 7, accounts of the file that the routes cannot change**, so that the deployment's list
  is always true. Not taken because a built-in account can be given another result (0012), a
  suite that brings its numbers may want one of them to time out for one test, and a reset
  brings the list back.
- **To 8, a reset that removes the file's accounts too.** Simpler. Not taken because one call
  in a suite's teardown would then empty a shared mock until its next restart, which is the
  second case of the context.
- **To 9, a file read again when it changes.** Not taken because a ConfigMap changes under a
  running pod at a moment nobody chose, in the middle of a test run or not, and a restart is a
  moment somebody chose.
- **To 10, a ConfigMap of the chart, filled from a value.** Not taken for the reason of 1.

## Consequences

- **The repository still holds no number of SK's and none of a person.** The file is the
  deployment's: a ConfigMap or a Secret there, in no file here. Tests, examples and documents
  use pairs made by the mock's own rule with a number above 11.
- **Whoever writes the file answers for the numbers in it**, as whoever sends a `PUT` does.
- **The path of the file is in the log**, in the line that says how many accounts were read
  and in the line of a refusal. A path that holds a number puts it there.
- **A mistake in the file is an outage of the mock**, not a warning: the pod restarts until
  the file is right. That is the price of 4.
- **A changed file needs a restart**, and the chart does not make one: it does not know the
  ConfigMap. It is the one configuration of the mock whose change does not replace the pod
  (`helm/mobile-id-mock/CRITERIA.md`, D5; D1 names the file as its one exception).
- **What a mock does is no longer known from `README.md` and the routes' history alone.** With
  a file that changes a built-in account, the table of "Accounts and outcomes" is not true of
  that mock even after a reset. `GET /admin/accounts` says what is.
- **A reset is not "the built-in accounts and no other" any more** where there is a file. A
  suite that counted on an empty mock after a reset counts on a mock without a file.
- **Anyone who can reach the mock can still change or remove an account of the file** for
  everybody, until the next reset (0012, "Consequences").
- **The file brings the accounts back, not the sessions.** A rollout still ends every open
  session ([0007](0007-the-chart-follows-the-mock.md)).
- **The name in the file is used only when the PKI issues the leaf**, as for every added
  account (0012).
- 0012 stands but for three points: its point 7 where it says added accounts are gone with the
  process, its list of what is not part of it, and `reset` in its points 1 and 3.
- `README.md` describes the file under "Accounts from a file", has the variable in its
  configuration table and names the file under "Known differences"
  ([0005](0005-own-choices-are-listed.md)).

## Evidence

- What a restart did to added accounts before this: 0012, "Consequences"; `WireFormatSpec`, "a
  session of a pair that is not an account ends as NOT_MID_CLIENT".
- The file's accounts, their labels and their place in the list: `AccountsFileSpec`, "the
  accounts of the file are added accounts with the labels A1, A2 in the order of the file,
  listed after the built-in ones".
- A saved list is a file: `AccountsFileSpec`, "the list a running mock answers is a file
  another one starts with, and has the same list".
- The routes and the reset: `AccountsFileSpec`, "an account of the file is replaced and removed
  like any added one, and a reset goes back to the file"; `TestAccountsSpec`, "a registry that
  is given accounts to start with has them under the labels A1, A2 and goes back to them when
  it is reset".
- No file, and an entry that changes nothing: `AccountsFileSpec`, "without a file, and with one
  that has no account, the mock starts with the built-in accounts", "an entry for a built-in
  account with the result and the name it was built with changes nothing".
- The refusals and their wording: `AccountsFileSpec`, "the mock does not start with a file it
  cannot use, and says which entry and why without a number of it", "the mock does not start
  with a file that is not there", "… with a directory for a file", "… with a value that is no
  path".
- The byte order mark and the white space around the path: `AccountsFileSpec`, "a file with a
  byte order mark in front, and a path with white space around it, are read all the same".
- The process ends: `JarStopSpec`, "the jar does not start with an accounts file it cannot use:
  one line in the log, exit code 1".
- The log: `LoggingSpec`, "the accounts of a file are logged by label and count, and a file
  that is refused by the position of its entry: no number of either".
- The chart: `deployment`, "sets the port, the PKI and the mock's settings with the mock's
  defaults", "passes config through under the mock's own variable names", "refuses an accounts
  file whose path is not absolute"; `scripts/chart.sh`, "the chart's environment is the mock's".
- Not shown: the mock in a container with a mounted file. The specs read files in the build's
  JVM, the jar is started once with a file it refuses, and `scripts/e2e.sh` installs the chart
  without a file (`README.md`, "Known gaps"). An account of a file with a PKI is as untried as
  any added account (0012, "Evidence").
