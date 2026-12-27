# Linux usage log scanner

The daemon usage worker runs one helper per eligible plain log. The worker passes a read-only file
descriptor, the cursor offset, and the end recorded by stat. The helper exits if the worker closes
its pipe. Only the executable beside `usage-worker.cjs` is eligible.

Go returns candidate records with their original byte offsets. The minimum size applies to the
unread part of a file.

| Readers                   | Minimum | Records sent to the worker                             |
| ------------------------- | ------- | ------------------------------------------------------ |
| Codex                     | 8 MiB   | Usage and context changes, plus fork replay timestamps |
| Pi                        | 8 MiB   | Session headers, model changes and usage               |
| CodeBuddy, Qoder, MiniMax | 8 MiB   | Usage fields and model completions                     |
| DeepSeek                  | 16 MiB  | Session and request headers and usage samples          |
| ZCode                     | 16 MiB  | Assistant messages and direct model counters           |
| Claude Code, Antigravity  | 128 MiB | Lines with their usage literal                         |

For DeepSeek and ZCode, the helper also passes potential matches with escaped keys or values.
For Pi, it can replace a validated `"text"` string of at least 8 KiB with an empty string before
transfer. The original log stays intact.

The TypeScript readers still own request identity, token deltas, replay, and model normalization.
SQLite commits each cursor with its rows and prices requests using the current rates. The helper
never opens the database.

The worker validates the whole response before calling a reader. For DeepSeek, ZCode, Claude Code,
and Antigravity it first samples 64 KiB. It stays in TypeScript if matching records exceed 1/32 of
the sample for DeepSeek and ZCode or 1/8 for Claude Code and Antigravity. The helper applies its
limit after reading 1 MiB. DeepSeek and ZCode use 1/32 and the other readers use 1/8. The worker
retries in TypeScript for oversized replies, unsupported inputs, older helpers that reject a
mode, or helper errors. Cancellation stops both paths.

Both scanners discard records longer than 64 MiB before the newline. This bounds the memory spent
on single records such as embedded attachments and damaged logs. The discarded record can contain
usage or metadata the reader needs to count later requests. Within the limit, a record that needs
more space than the helper can return goes to TypeScript when it could matter to the reader.

An unfinished record within the limit stays at its starting offset until the writer appends a
newline. If the record exceeds the limit, the cursor advances through the discarded bytes. On
append, the scanners skip the remainder up to the first newline. The persisted cursor lets a
worker from before the limit restart safely. The `--bounded` argument ensures that workers and
helpers from different versions fall back to TypeScript.

Compressed logs, small logs, and ZCode's SQLite database stay in Node.

From the repository root, run `native/usage/build.sh OUTPUT_DIRECTORY` to build both Linux executables.
The helper uses the Go standard library. No service or installation step is required.

Run `(cd native/usage && go test ./...)` to check line boundaries, timestamp handling and message
selection. On Linux, run `node native/usage/check.mjs` to build the worker in a temporary directory
and compare its rows, cursors, buckets, and priced summaries with and without the helper. The mixed
DeepSeek, ZCode and Pi case includes escaped fields, repeated usage samples, reported costs and
requests around the long-input threshold.

Add `--bench` for five alternating imports of the mixed sessions and separate Codex, Pi and
Claude Code logs. Add `--ascii` for ASCII payloads. The timer starts before the scan request and
stops after the priced summary. Worker startup, fixture generation, and database verification are
outside the timer.
