# Linux usage log scanner

The daemon usage worker runs one helper per eligible plain log. The worker passes a read-only file
descriptor, the cursor offset, and the end recorded by stat. The helper exits if the worker closes
its pipe. Only the executable beside `usage-worker.cjs` is eligible.

Go scans complete lines and returns candidate records with their original byte offsets. The minimum
size applies to the unread part of a file.

| Readers                   | Minimum | Records sent to the worker                             |
| ------------------------- | ------- | ------------------------------------------------------ |
| Codex                     | 8 MiB   | Usage and context changes, plus fork replay timestamps |
| Pi                        | 8 MiB   | Session headers, model changes and usage               |
| CodeBuddy, Qoder, MiniMax | 8 MiB   | Usage fields and model completions                     |
| DeepSeek                  | 16 MiB  | Session and request headers and usage samples          |
| ZCode                     | 16 MiB  | Assistant messages and direct model counters           |

For DeepSeek and ZCode, the helper also passes potential matches with escaped keys or values.
For Pi, it can replace a validated `"text"` string of at least 8 KiB with an empty string before
transfer. The original log stays intact.

The TypeScript readers still own request identity, token deltas, replay, and model normalization.
SQLite commits each cursor with its rows and prices requests using the current rates. The helper
never opens the database.

The worker validates the whole response before calling a reader. For DeepSeek and ZCode, it checks
the first 64 KiB and stays in TypeScript if matching lines exceed 1/32 of that sample. After 1 MiB
the helper also checks that ratio across the scan. Other readers use a limit of 1/8 in the helper.
Dense records cost more to transfer than to read in place. The worker retries in TypeScript for
oversized replies, unsupported inputs, older helpers that reject a mode, or helper errors.
Cancellation stops both paths.

Claude Code and Antigravity use a single byte search in Node. Compressed logs, small logs and
ZCode's SQLite database also stay in Node.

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
