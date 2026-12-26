# Account service workers

The Node.js account service keeps its HTTP listener, SQLite store, registration, login,
grant signing, authorization and update jobs. The same Go executable has two independent
modes. Neither mode requires a database driver, a new listener or a database migration.

## Deploy the distribution worker

Build from the repository root on Linux with a trusted Go 1.26.10 or newer toolchain.
Use a private staging directory outside the web root.

```sh
stage=$(mktemp -d)
sh native/account/build.sh "$stage"
go version -m "$stage/tutti-account"
node native/account/check-distribution.mjs "$stage/tutti-account"
```

The script prints SHA-256 checksums for the executable and Go's BSD license. It builds
offline with cgo disabled, checks for unexpected dependencies and compares toolchain
license notices. The default target is Linux on the build machine's architecture.
For a different Linux target set `GOARCH=amd64` or `GOARCH=arm64` and run the check on
that target. The check uses loopback, disposable accounts and a temporary installer.
It suspends its own test worker during a burst and checks fallback and restart.

Verify the staged checksums against the build output. Install `tutti-account` and
`GO-LICENSE` together under a trusted directory. The executable must belong to root or
the service user and must have no group or other write permission. Protect its parent
directories and any symlink targets too. The worker runs as the service user and has
that user's filesystem permissions.

Deploy `account-service.mjs`, `management.mjs` and `relay-pool.mjs` together. Add the
absolute executable path to the existing account unit's environment and restart it.

```sh
TUTTI_WORKSPACE_ACCOUNT_EXECUTABLE=/opt/tutti/accounts/tutti-account
```

Keep `TUTTI_WORKSPACE_INSTALLER` pointed at the published installer. Replace it atomically.
Leave the existing HTTP and private verification routes in place. Keep proxy caching off.
Pass through `If-None-Match`, `ETag` and `Accept-Encoding` on `/api/workspace/roster`.
Disable dynamic proxy compression there to preserve strong validators.

The first installer lookup or eligible compression request starts one persistent
`distribute` child. The unit logs `Workspace distribution worker ready` or
`Workspace distribution worker fallback` on state changes. Unset the variable and restart
to run entirely in Node. The separate public directory fetcher below stays opt-in.

## Distribution and authorization

The child receives an empty environment, the installer path and private pipes. It reads
the public installer revision, checks file identity and metadata before reusing it, and
drops missing or invalid data. The installer limit is 1 MiB. Node still owns release
decisions, signing keys and manual update claims. Concurrent installer reads share a
pending lookup. Machine pollers also share a two-second check interval.

Each pipe frame starts with a four-byte big-endian length. A zero-length request asks
for the revision. A nonempty request contains one stable roster or a public directory
projection. The child returns a framed decimal revision, gzip stream or empty result.
Only one request can occupy the pipe. A busy worker leaves new work with Node.
An absent, unsafe or failed worker falls back to Node. A stalled worker is killed
after 750 ms. Restart attempts have a five-second cooldown.

The first eligible read can return plain JSON while Go prepares gzip. Node compares
the decompressed result to the exact input before reusing it for a client that accepts
gzip. This applies to bodies from 4 KiB through 2 MiB. Machine-specific tickets,
update jobs, account profiles, cookies and request headers stay out of the pipe.
Roster projections contain tenant-scoped IDs, names and public keys.

Every roster poll checks the current grant, active machine generation and account
status, processes presence and update reports, and computes relay routes. Only
signature verification of an exact token digest can be reused. A bounded tenant
cache reuses machine rows and stable roster bytes until a local SQLite change, an
external commit or browser expiry. The strong ETag covers the selected representation,
including any current tickets and update request. A matching conditional GET returns
304 with the same ETag and no body. The daemon may reuse a matching in-memory roster
only for the same credential and live lease. A failed lookup or denial never renews it.
Older clients continue receiving the full JSON response.

## Optional public directory fetcher

The optional Go worker fetches the public Kettu directory for one refresh. The account
service still runs with Node.js. It uses the Go fetcher only when the operator sets
`TUTTI_WORKSPACE_MARKET_EXECUTABLE` to the absolute path of a trusted binary. Unset that
variable and restart the account service to use its built-in fetcher with the same database.

### Check the fetcher locally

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

### Fetcher ownership and failure behavior

The fetcher accepts one literal argument, `refresh`. It gets an empty environment and no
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

[HTTP verification](./verification.md) describes the synthetic comparison and its limits.
