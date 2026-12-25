# Account service market worker

The optional Go worker fetches the public Kettu directory for one refresh. The account
service still runs with Node.js. It starts no worker unless the operator sets
`TUTTI_WORKSPACE_MARKET_EXECUTABLE` to the absolute path of a trusted binary. Unset that
variable and restart the account service to use its built-in fetcher with the same database.

## Build and check locally

Use Go 1.26.10 or newer and a Node.js version that supports `node:sqlite`. Run these commands
at the repository root. The tests use loopback HTTP, disposable SQLite files and synthetic
accounts. The standalone production binary contacts the public directory when run with
`refresh`. The tests use a separate binary whose transport only connects to loopback.

```sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
node --test --test-concurrency=1 tools/workspace/account-service.test.mjs
(
  cd native/account
  CGO_ENABLED=0 go build -trimpath -o "$work/tutti-account-market" .
  go vet ./...
  go test -count=1 -timeout=60s -v ./...
  CGO_ENABLED=0 go test -c -o "$work/account.test" .
)
node native/account/benchmark.mjs "$work/account.test"
```

The benchmark uses four pages of 250 public items. It alternates the Node and Go fetchers
after one warm-up each. Each of seven rounds measures one refresh and 32 authenticated cache
hits at concurrency four. Each read checks the HTTP status and every response byte. An
unexpected upstream page, extra refresh or mismatched body fails the run. Times are in
milliseconds. The Node CPU columns exclude the child process. The elapsed time includes it.

To include the version before the shared response cache, run this in the same shell.

```sh
mkdir "$work/base"
for module in account-service management identity avatars registration relay-pool
do
  git show "6b48fba83:tools/workspace/$module.mjs" > "$work/base/$module.mjs"
done
node native/account/benchmark.mjs "$work/account.test" "$work/base/account-service.mjs"
```

## Ownership and failure behavior

The worker accepts one literal argument, `refresh`. It gets an empty environment and no
account database path, caller URL, headers, tokens, or cookies. It runs under the service
user. The executable and its parent directories must be protected from untrusted writes.
An empty environment does not isolate the process from files accessible to that user.

The worker uses a fixed HTTPS endpoint and places only a validated cursor in its query.
It rejects redirects and incomplete or inconsistent pages. All pages share a 20-second
deadline, a 64-page limit and an 8 MiB decoded body limit. It counts unique IDs across
all entries, including private and unsupported kinds. Only public entries with an explicit
official flag and a supported kind enter the output. A repeated ID replaces the value
at the first position. The worker prints one JSON array after the final page succeeds.

One pending refresh serves all viewers. Node reads the output only on a successful exit
and bounds it at 32 MiB to allow for fields added to sparse upstream entries. Node writes
the same `public_market_snapshot` row before publishing the new result. It reuses response
bytes for that snapshot, with a separate official view for authorized administrators.
Every request still passes through the current session and role checks.

A missing binary, timeout, invalid output, upstream failure or failed commit retains
the previous snapshot and marks it stale. Without a saved result, the mirror reports
`checkedAt: null`. A successful empty listing requires an explicit total of zero. Node
owns the 45-second visible refresh interval, five-minute idle refresh, 1.5-second visible
fallback and exponential retries from 15 seconds to five minutes. Shutdown aborts the
pending worker before the account store closes.

## Scope

A separate Go account server would need compatible password derivation, provider
integrations, request handling and SQLite transactions. Machine grants, release and
revocation checks, relay routes, and live update jobs depend on current rows and
in-process state. Splitting those checks between authorities could leave a revoked
machine or browser active. They stay together in the account service. The worker adds
no database driver, listener, proxy, migration, or deployment change.

[HTTP verification](./verification.md) lists observed results and the limits of the comparison.
