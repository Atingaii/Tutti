# Account HTTP coverage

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

## Local benchmark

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
