# Linux workspace update transfers

The installed daemon looks for `tutti-update-arm64` or `tutti-update-amd64` beside
`workspace-update.cjs`. The installer uses the copy in the active release under the install lock.
Both callers accept a regular file owned by the workspace user with mode 0700, 0750, or 0755.
Neither caller searches `PATH` or accepts a helper path from the environment.

## Update contract

- `release ORIGIN PUBLIC_KEY` downloads the installer and its detached signature concurrently.
  The public key is the enrolled Ed25519 key in base64 SPKI format. Each request has a 30-second
  deadline. The helper rejects redirects, installers over 32 KiB, and signatures of the wrong
  length. It verifies the exact bytes before writing the 64-byte signature followed by the
  installer to stdout. The daemon verifies this pair again before applying its existing origin,
  revision, confirmation, and migration rules. No helper response can authorize a restart.
- `archive URL SHA256 FILE` creates a private file exclusively in the installer's staging directory.
  It hashes the download as it writes and checks the close result before reporting success.
  Only HTTPS redirects are allowed. The deadline is 180 seconds per attempt, with one retry for
  a timeout or transient HTTP status. The caller may unpack the archive only after exit zero.
  The official runtime still requires its separately signed checksum list. A local runtime archive
  still goes through `sha256sum`.

A missing or unsuitable helper keeps the curl path available. Exit 78 selects curl before any
request when a proxy or `CURL_CA_BUNDLE` is configured. Fresh installs, interactive downloads,
and archive downloads with a curl configuration file also use curl. A failed verification stops
the update. The helper cannot install a service, edit the binding, or change the trust file.

## Build and verify

Use Go 1.23 or later. The build produces both static Linux executables. Run the checks from
the repository root as a regular Linux user with the project dependencies and installer tools.
Use a short temporary directory so the control socket fits the daemon's path limit.

```sh
helpers=$(mktemp -d)
native/workspace-update/build.sh "$helpers"
(cd native/workspace-update && go test -count=1 ./...)
pnpm exec vite build -c vite.daemon.config.mts
node native/workspace-update/check.mjs "$helpers" out/daemon
node native/workspace-update/check.mjs "$helpers" out/daemon --bench
```

The check runs the bundled updater, signed installer, and service installation CLI with a
temporary home, a local HTTPS server, and a framed Unix control socket. It substitutes local
commands for systemd and logind and replaces the price fetch. It exercises both the helper and
the curl fallback. A corrupt signature or archive must leave the service alone. A late turn
change must cancel the restart and remove the resume file. A successful restart must save the
expected turn. A failed connection must restore the previous release.

The benchmark alternates five runs per path on the same staged package. Each JSON line records
wall time in milliseconds, request count, and archive size. The transfer check reads back the
result and verifies its digest outside the timed interval. The idle update includes the normal
two-second pause between service samples.

## Measurement limits

On Linux ARM64 with Go 1.27.5 and Node 22.23.5, a separate comparison against `6b48fba83`
used the same prebuilt service CLI and built the two updater entries with Vite. Both clients used
the same loopback certificate and public CA bundle. All 30 runs passed. Times below are medians
and ranges in milliseconds for five alternating runs per side.

| Operation                                     |                     Previous |                  With helper |
| --------------------------------------------- | ---------------------------: | ---------------------------: |
| Download and verify the same 17,990,756 bytes |    185.77 (179.94 to 194.94) |      91.01 (88.37 to 112.92) |
| Check an installed revision                   |    154.73 (147.78 to 157.72) |    133.82 (127.77 to 162.32) |
| Update an idle computer                       | 3187.22 (3121.23 to 3262.80) | 3128.75 (3100.96 to 3178.29) |

The transfer saved a second pass over the file. A separate syscall trace counted 2,859 reads
and 2,203 writes for curl and the checksum command, versus 797 reads and 1,107 writes for Go.
The check and full update ranges overlap. With only the fixture CA in the custom trust file,
the median check took 117 ms before and 132 ms after. Trust store setup affects short checks.

Including both architectures grew this compressed package from 13,198,531 to 17,990,756 bytes.
At 10 Mbit/s the additional bytes alone take about 3.8 seconds. Real download time depends on
the network. These measurements exclude a live relay, real systemd startup, and the upstream
price feed. AMD64 was cross-compiled and inspected. Only ARM64 ran the service fixtures.
