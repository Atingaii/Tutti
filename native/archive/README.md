# Linux transfer comparison

The remote host uses Node's incremental CRC-32 for ZIP members. File and ZIP
reads that go over a channel fit its 65,512-byte payload. A 64 KiB read used
to leave 24 bytes for a second encrypted frame. Stream credit can still split
a read. The standalone SHA-256 pass keeps its own 64 KiB buffer.

The Go reader in this directory is an experiment. No shipped process loads
or starts it. It uses the Go standard library and builds in a temporary
directory. The Go distribution includes its BSD-3-Clause notice in `LICENSE`.

## Reproduce

Use a non-root Linux account, the repository dependencies, Node 24, Go, and
a checkout with commit `6b48fba83`. From the repository root, run each
command separately on an idle machine.

```sh
export GOMAXPROCS=1 GOFLAGS=-p=1 RAYON_NUM_THREADS=1
uptime
nproc
nice -n 18 node native/archive/compare.mjs
nice -n 18 node native/archive/compare.mjs --profile
nice -n 18 node native/archive/compare.mjs --digest
```

The script builds private Vite bundles. The original uses the two transfer
modules at that commit. Node uses the working tree. Go replaces the original
payload loops and upload hash pass in memory. All three use the same current
protocol code. The Go child receives an already-open regular file on stdin
and numeric bounds for range reads. It writes data to stdout and the ZIP CRC
to a separate pipe. Only the parent handles project scope, path resolution,
traversal, archive names, ZIP and ZIP64 records, stream credit, temporary files,
and publication. Passing path lists to a second archive writer would require
another path lookup and another implementation of these ZIP rules.

Each run creates a fresh project, paired device keys, and 16 MiB plus 79 bytes
of random data. A warmup precedes six rounds per case. The starting variant
rotates after each round. The script records time, Node CPU, encrypted transport
frames in both directions, byte counts, and child starts. It fails on incorrect
bytes, unexpected child counts, or protocol errors. The profile run samples
V8 separately. Node CPU excludes the Go child.

The ZIP case includes collecting the producer's output. The web case runs
`HostLink.request('file.archive')` through `RemoteServer` until the bytes
arrive. Desktop cases run the data lane through the real client and host,
including file sync and publication. Both peers use Node crypto and a paired
in-memory transport. One transfer runs at a time with a warm filesystem cache.
These measurements exclude real network delay, browser rendering, and saving
the web Blob.

The differential checks compare ZIP and forced ZIP64 bytes, read contents with
JSZip and CRC checks, and cover Unicode, empty folders, skipped nested symlinks,
project escapes, permissions, selection limits, file growth, byte ranges,
stalled credit, cancellation, checksum rejection, and partial-file cleanup.
The existing host tests cover depth and entry-count boundaries, short writes,
early EOF, and collision handling.

## Results on Linux arm64

Go took longer than the current Node implementation in every case. These are
medians in milliseconds with the min and max in parentheses. The four-core
host ran Node 24.22.2 and Go 1.27.5. All 90 timed samples passed byte checks.

| Case           |      Original |          Node |            Go |
| -------------- | ------------: | ------------: | ------------: |
| ZIP producer   |   90 (87-154) |    35 (30-67) | 119 (108-313) |
| Web ZIP        | 182 (164-191) | 176 (159-180) | 271 (247-285) |
| Desktop ZIP    | 275 (265-296) | 248 (231-280) | 355 (312-380) |
| Desktop file   | 254 (233-277) | 222 (213-229) | 339 (313-379) |
| Desktop upload | 260 (248-290) | 249 (230-265) | 375 (337-378) |

The baseline CRC loop accounted for 160 of 387 V8 samples in the producer
and 163 of 980 in the desktop ZIP transfer. The Go producer spent 39 of 317
Node samples assembling pipe buffers in `fromList` and 24 spawning the child.
Encryption, flow control, and disk writes still run on the host. The web ZIP
transfer used 317 frames instead of 586. Timings for web ZIP and desktop
uploads varied too much to claim a latency improvement for either.

The separate `--digest` run changes only the SHA-256 pass before an upload.
The time to open the lane includes stat, hash, and close. The median was
37 ms (24-39) for Node, 17 ms (16-32) with a 1 MiB Node buffer, and 37 ms
(30-42) with Go. Complete uploads took 251 ms (233-266), 248 ms (229-305),
and 329 ms (311-369) respectively. The larger buffer had no clear effect
on total time. The Go hash time alone does not explain the whole upload gap.

These results cover a single large file and an empty directory. They do not
measure amd64, physical 4 GiB files, many simultaneous transfers, or slow
disks. The Go prototype does not translate every mid-read OS error into
Tutti's localized errors. The host still owns all path and permission checks.
