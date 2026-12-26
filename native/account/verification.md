# Account HTTP verification

## Distribution and repeat polls in 0.1.131

The original account suite passed 56 tests. The updated suite passed 59 tests both in
Node and with the distribution worker enabled through a local test preload. The preload
provided the built binary and an unsigned synthetic installer. It preserved each test's
injected release, mail, OAuth and marketplace providers.

The [distribution check](./check-distribution.mjs) compares complete decoded bodies
and statuses from the same fixtures across Node, the production Go binary, a missing
binary, an unsafe file mode and a broken pipe protocol. It covers operator and member
directory access, account disablement, external SQLite revocation, gzip opt-out,
conditional GET, atomic installer changes and removal. During a 96-request burst it
suspends the child, checks 32 current workspace reads, 32 conditional hits and 32 denials,
then checks that a replacement child starts after the cooldown. No test needs a live
credential or external service.

### Run the comparison

From the repository root on Linux, build a worker for this machine as described in
[the deployment notes](./README.md). The `stage` variable below names that private
staging directory. The comparison uses the account modules at `a5b755f2c` as its baseline.

```sh
mkdir "$stage/base"
for module in account-service management identity avatars registration relay-pool
do
  git show "a5b755f2c:tools/workspace/$module.mjs" > "$stage/base/$module.mjs"
done
node --test --test-concurrency=1 tools/workspace/account-service.test.mjs
node native/account/check-distribution.mjs "$stage/tutti-account"
for size in 1 40
do
  node native/account/polls.mjs "$stage/tutti-account" "$stage/base/account-service.mjs" "$size"
done
```

### Observed results

The [poll benchmark](./polls.mjs) ran on Linux arm64 with Node 24.22.2 and Go 1.27.5.
The HTTP client, account services and worker shared one CPU on a busy machine. After a
warm-up the order reversed each round. Each cell is the median and range in milliseconds
across seven batches of 96 loopback requests at concurrency four. All 16,128 measured
responses passed status and byte checks. The original service always sends full rosters.
The conditional case replays the current tag where available. The full case omits it.

| Request                     | Machines |                  Original |           Node fallback |            Node with Go |
| --------------------------- | -------: | ------------------------: | ----------------------: | ----------------------: |
| Conditional roster          |        1 |   77.02 (69.19 to 109.40) | 48.39 (42.49 to 145.13) |  51.56 (43.48 to 74.40) |
| Conditional roster          |       40 |   95.01 (81.19 to 174.50) |  47.80 (43.31 to 76.35) |  51.43 (42.99 to 81.70) |
| Full roster                 |       40 |   95.81 (79.68 to 122.05) |  60.86 (55.49 to 72.65) | 90.90 (73.91 to 186.13) |
| Workspace directory         |       40 | 110.95 (106.20 to 121.92) | 86.68 (65.10 to 172.38) |  69.65 (64.58 to 99.18) |
| Internal grant verification |       40 |    70.57 (63.60 to 87.88) |  53.08 (45.64 to 80.90) |  50.84 (47.53 to 82.24) |

The shared Node changes account for the repeat-poll gains. A separate CPU profile
showed 347 baseline signature-verification samples versus two in Node and one with
Go enabled. Preparing SQL statements in management accounted for 133 baseline samples
and none in the two new modes. Socket writes and the HTTP client still occupied the
same core. These local timings include client overhead and exclude TLS, Nginx and WAN
latency. The workspace measurement covers the directory API only.

Conditional hits cut response bodies from 871,968 bytes per 40-machine batch to zero.
For full rosters, Go gzip cut the median to 415,648 bytes (395,808 to 415,648). Some
initial requests received plain JSON during preparation. Client CPU rose from a median
32.50 ms (27.42 to 37.91) with plain Node to 60.16 ms (46.11 to 155.81) with gzip.
The client profile showed time in zlib. The worker saves bandwidth on large full
responses. These measurements do not establish a separate latency gain from Go.

## Historical marketplace comparison in 0.1.130

Each row lists the response statuses observed on a loopback server. The original column
covers the unmodified 56-test account suite. A second run used a local test preload to
enable the Go worker at startup except where a test supplied its own upstream function.
All 56 tests passed in each run. The second run made 55 loopback refresh requests.
All account response counts matched by method, route and status.

The comparison column covers the separate [HTTP and SQLite checks](./verify.mjs) with
both implementations. A dash means that run did not reach the route. Every HTTP handler,
including the origin, session, role and grant checks, stays in Node.

| Method and path                             | Original                                    | Comparison              |
| ------------------------------------------- | ------------------------------------------- | ----------------------- |
| `DELETE /api/workspace/machines/:id`        | 200, 403, 404                               | -                       |
| `GET /api/v1/me`                            | 200                                         | -                       |
| `GET /api/workspace`                        | 200, 401, 429                               | 200                     |
| `GET /api/workspace/oauth/github/callback`  | 303                                         | -                       |
| `GET /api/workspace/oauth/google/callback`  | 303, 400, 403                               | -                       |
| `GET /api/workspace/oauth/providers`        | -                                           | 200                     |
| `GET /api/workspace/registration`           | -                                           | 200                     |
| `GET /api/workspace/relay-network`          | 200, 401                                    | -                       |
| `GET /api/workspace/reset-check`            | -                                           | 200, 503                |
| `GET /api/workspace/roster`                 | 200, 401                                    | 200, 401                |
| `GET /api/workspace/signup-check`           | -                                           | 200, 503                |
| `GET /internal/verify`                      | 200, 401                                    | 200, 401                |
| `PATCH /api/v1/me/clients/current`          | 200                                         | -                       |
| `POST /api/oauth/revoke`                    | 200                                         | -                       |
| `POST /api/oauth/token`                     | 200, 400                                    | 200                     |
| `POST /api/v1/relay/token`                  | 200, 401                                    | 200                     |
| `POST /api/workspace/enroll`                | 200, 400, 401, 409                          | -                       |
| `POST /api/workspace/enrollments`           | 200, 401                                    | -                       |
| `POST /api/workspace/login`                 | 200, 400, 401, 403, 409, 429, 503           | -                       |
| `POST /api/workspace/logout`                | 200, 403                                    | -                       |
| `POST /api/workspace/manage`                | 200, 400, 401, 403, 404, 409                | 200, 401, 403           |
| `POST /api/workspace/market-directory`      | 200, 401                                    | 200, 400, 401, 403, 413 |
| `POST /api/workspace/memory-index`          | 200, 400, 401, 409                          | -                       |
| `POST /api/workspace/mobile-ticket`         | 200, 403                                    | -                       |
| `POST /api/workspace/oauth/finish`          | 200, 400, 401, 403, 409                     | -                       |
| `POST /api/workspace/oauth/start`           | 200                                         | -                       |
| `POST /api/workspace/oauth/unlink`          | 200, 403                                    | -                       |
| `POST /api/workspace/password`              | 200, 400, 403                               | -                       |
| `POST /api/workspace/profile`               | 200, 400, 409                               | -                       |
| `POST /api/workspace/profile/avatar`        | 200, 401, 409, 502                          | -                       |
| `POST /api/workspace/register`              | 200, 400, 403, 408, 409, 413, 415, 422, 503 | -                       |
| `POST /api/workspace/registration-code`     | 200, 400, 403, 429, 503                     | -                       |
| `POST /api/workspace/relay-nodes/claim`     | 200, 400, 401                               | -                       |
| `POST /api/workspace/relay-nodes/heartbeat` | 200, 401                                    | -                       |
| `POST /api/workspace/relay-nodes/prepare`   | 200, 401                                    | -                       |
| `POST /api/workspace/relay-token`           | 200                                         | -                       |
| `POST /api/workspace/reset-code`            | 200, 403, 429                               | -                       |
| `POST /api/workspace/reset-password`        | 200, 400, 422                               | -                       |
| `POST /api/workspace/update-computer`       | 200, 404, 409                               | -                       |
| `POST /api/workspace/username`              | 200, 401, 403, 409                          | -                       |
| `POST /api/workspace/verify-email`          | 200, 422                                    | -                       |
| `POST /api/workspace/verify-email-code`     | 200, 401                                    | -                       |
| `PUT /api/workspace/device-key`             | 200, 400, 403, 409                          | -                       |
| `PUT /api/workspace/preferences`            | 200, 400, 401                               | -                       |
| `PUT /api/workspace/sidebar`                | 200, 400                                    | -                       |

The comparison also sends an unsupported `GET /api/workspace/market-directory` and expects 404. Its controlled upstream returns 200, 302, 500 and 503. The browser endpoints expose a
stale snapshot on a failed refresh. They do not forward the upstream status.

The comparison checks exact stored item JSON and timestamps, response headers, authorized
public and official projections, disabled accounts, role changes, tenant-scoped machine and
browser rosters, and relay verification. It covers refresh coalescing, rejected pages, retry
spacing, empty success, failed writes, missing executables, shutdown, and reading the other
mode's SQLite snapshot after restart. The original suite covers OAuth, mail and challenge
proofs with injected providers. Neither run uses production accounts or external providers.

Only the public directory refresh moves to Go. The comparison does not establish parity for
an independent Go account server. The test transport rewrites the fixed public request to
loopback. It does not measure live TLS, upstream load, or production traffic.

### Local market benchmark

The shared response cache reduced warm read time on the synthetic fixture. Choosing Go
increased refresh time. Keep the worker opt-in. The two cached paths had overlapping
ranges. This run cannot establish a warm read advantage for either fetcher.

The table shows median elapsed milliseconds and the range across seven interleaved rounds
on Linux arm64 with Node.js 22.23.5 and Go 1.27.5. The [benchmark](./README.md) checks each
response against 519,995 expected bytes. All 693 measured responses matched and the upstream
received 84 page requests. These figures exclude warm-up.

| Account service                       | One refresh            | 32 cache hits at concurrency four |
| ------------------------------------- | ---------------------- | --------------------------------- |
| Original Node at `6b48fba83`          | 40.31 (30.97 to 46.99) | 224.84 (215.92 to 248.78)         |
| Node with cached response bytes       | 35.57 (28.95 to 45.93) | 60.75 (52.65 to 68.71)            |
| Go refresh with cached response bytes | 73.07 (68.62 to 77.83) | 62.10 (57.81 to 110.95)           |

A separate CPU profile of the original service showed time in `send` and socket writes.
Reusing the serialized bytes reduced median account process CPU for the 32 hits from
204.88 ms to 25.27 ms with Node and 26.95 ms with Go. The client used more CPU than
the service on the cached paths. The warm numbers include this client and the local
HTTP connection. A separate Go CPU profile put most worker time in page decoding and
normalization, including the locale and theme fields. Each Go refresh also starts a process
and transfers the validated array back to Node. No child runs on a cache hit. The benchmark does not predict production
throughput or external network latency.
