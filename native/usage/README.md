# Linux usage log scanner

The daemon usage worker runs one helper per eligible plain log with at least 8 MiB left to read.
The worker passes a read-only file descriptor, the cursor offset, and the end recorded by stat.
The helper exits if the worker closes its pipe. Only the executable beside `usage-worker.cjs` is eligible.

Go scans complete lines for Codex, Pi, CodeBuddy, Qoder, and MiniMax.
It skips ordinary Codex tool output and tracks the latest skipped timestamp for fork replay.
It returns candidate lines and their original byte offsets over a private pipe.
The existing readers own request identity, token deltas, replay, and model normalization.
SQLite still commits each cursor with its rows and prices requests using the current rates.

The worker validates the whole response before calling a reader.
Claude Code and Antigravity already use a single byte search, so they stay in Node.
Compressed and small logs use TypeScript directly. After 1 MiB, the helper gives up if selected text
exceeds one eighth of bytes read. Dense logs cost more to copy than to read in place.
The worker also retries in TypeScript for oversized results, unsupported inputs, or helper errors.
Cancellation stops both paths.

From the repository root, run `native/usage/build.sh OUTPUT_DIRECTORY` to build both Linux executables.
The helper uses the Go standard library. No service or installation step is required.

Run `(cd native/usage && go test ./...)` to check line boundaries and timestamp handling.
On Linux, run `node native/usage/check.mjs` to build the worker in a temporary directory and
compare its rows, cursors, buckets, and priced summaries with and without the helper.
Add `--bench` for five alternating imports per reader on synthetic Codex and Pi logs, with Claude Code as a control.
Add `--ascii` for ASCII payloads. The timer starts before the scan request and stops after the
priced summary. Worker startup, fixture generation, and database verification are outside the timer.
