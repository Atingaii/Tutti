# Compare local Bot replays

Run `node tools/bot-eval/evaluate.mjs` for the bundled synthetic fixture. Its results describe scripted events. The command reads one JSON file, prints metrics to stdout and makes no network requests.

For an authorized, redacted replay, run `node tools/bot-eval/evaluate.mjs /path/to/replay.json`. Use the shape in [synthetic.json](./synthetic.json). Set `source` to `authorized-redacted`, describe the measurement conditions in `conditions`, and set `models.baseline` and `models.enhanced` when known. Replace all private text and identifiers before use.

Each task has one goal and one set of required checks for both modes. Each mode supplies events in chronological order, with `at` in milliseconds.

| Event       | Meaning                                                                                                                                                                    |
| ----------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `execute`   | A worker performed an operation. Repeated `intent` IDs count as duplicate executions. Give a requested repair its own ID.                                                  |
| `call`      | One model call, with optional total `tokens`. Missing usage leaves the aggregate token count null.                                                                         |
| `follow-up` | The user had to ask for more information.                                                                                                                                  |
| `open`      | The user had to open a `session`. Count distinct session IDs per delivery.                                                                                                 |
| `report`    | A worker reported its result. The first report starts the acceptance clock.                                                                                                |
| `check`     | An independent assessment records the checks that `passed` on a particular `version`. A new assessment replaces the previous one for that version.                         |
| `complete`  | A user-facing completion claim for a `version`. A claim counts as false if the assessment found a missing requirement. A claim without an assessment counts as unverified. |
| `accept`    | The assessment confirms all requirements on this `version`. Each task can qualify once.                                                                                    |

Only qualified tasks contribute to the mean follow-ups, sessions opened and report-to-acceptance time. The false completion rate divides false claims by assessed completion claims. Call counts, duplicate executions and token totals cover all tasks, including unresolved ones. A zero denominator produces null.

## Replay one continuous conversation

From the repository root, run with Node.js 24.

```sh
node --experimental-transform-types tools/bot-eval/continuous.mjs
```

The command drives the real Bot manager and its persisted work records through one conversation about two projects named Harbor. The offline fixture supplies tool choices, a transcript, worker sessions, and a clock. The manager checks the paths and grants, handles a declined Archive change, and recovers a lost launch reply after a manager restart without creating a second worker.

The replay checks that "the second item" follows the displayed list after a background result. It applies an owner correction, continues the original task and session, rejects the old review evidence, and reads the latest file through the delivery API. It also checks that two separate assignments reuse one specialist. The JSON contains the task and session IDs, acceptance and result revisions, worker starts, duplicate executions, approval prompts, and notices. An assertion failure exits with a nonzero status.

The command removes its temporary project and state directories on completion or assertion failure. The numbers describe the host behavior in this fixture. Model judgment, real executor behavior, and desktop and web interactions require separate evaluation.
