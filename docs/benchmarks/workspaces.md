# Measuring project workspaces

Use these instructions with the [Linux test host setup](../../CONTRIBUTING.md#try-layerfs-on-a-linux-test-host). The results describe Tutti's Agent Host with a synthetic project. A person waiting for a model reply, an actual project build, or the upstream project's standalone filesystem benchmark can see very different costs.

## What the comparison covers

| Arm | Host                                                                                        | How the sessions start                                                   |
| --- | ------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------ |
| A   | Tutti 0.1.135 code at `a7ed20d50af4da7b9b01ea7cda8f31ceff67c960` with the benchmark fixture | Local and Git worktree, no LayerFS support                               |
| B   | Candidate                                                                                   | Local and Git worktree with `TUTTI_LAYERFS=0`                            |
| C   | Candidate                                                                                   | LayerFS 2.0.1 with explicit verification, one writable mount per session |

Compare B against A for ordinary sessions. Compare C against B for isolated work on the same host. Local is a one-session reference. It has no isolation and shares the source directory.

Each block runs all three arms in separate processes. The order rotates and reverses in pairs. Each arm rotates the order of the 1, 2, 4 and 8 session groups and two dependency strategies. The first cohort in a group gets a new host, project and data directory. The second gets new sessions on the same host and commit, after the first sessions have been closed or suspended. Their files and the reusable seed stay on disk. The test never drops the kernel page cache.

- **Source** compiles `libsample.c` separately in every session using the system C compiler.
- **Cache** prepares `libsample.o` once in the source fixture. Git worktree uses the project's copy and setup settings with `waitForSetup`. The LayerFS fixture copies that exact object, runs the same check and verifies its SHA-256. This models an approved cache transfer. It does not enable general import of ignored files, credentials, project scripts or build outputs in the product.

Each repo starts at the same fixed Git commit. It contains 2,048 deterministic headers and eight 1 MiB binary assets. A scripted ACP agent runs `pwd -P` on the first prompt. The fixture checks the directory against the host's session record, verifies Git HEAD and private-file exclusion, then builds and runs a C program. After the first test it scans the complete header set, makes a distinct edit per session, recompiles and checks the output again. LayerFS saves an explicit checkpoint and suspends. Local and Git worktree close their sessions. All sessions reopen and must pass the per-session file and executable checks. Local restores its tracked edit between cohorts.

No model, production account or remote compiler is involved. The Linux host, Git operations, file operations, compiler, LayerFS CLI, SQLite and FUSE mounts are real. Use [the upstream benchmark](https://layerfs.ai/benchmarks/) for its own workload and methodology. Its numbers are not inputs to this comparison.

## Reproduce

Use two isolated source directories on the same machine and filesystem. Check the Node version, lockfile and dependencies in both. Use a clean account environment, a short absolute `TMPDIR` on the test disk and a private HOME. Leave enough disk space for the two cohorts and initialization. The fixture requires more than 10 GiB free, a readable cgroup v2 CPU and memory controller, Linux procfs and GNU coreutils. Run one Vitest worker. Keep the machine, affinity, CPU quota, memory and swap limits, I/O policy, priority, compiler, Git and filesystem identical for A, B and C.

The previous host needs only these files from the candidate. Copy them into a disposable source export of the baseline. Never replace an existing checkout.

```text
src/agent-host/integration/workspace-load.test.ts
src/agent-host/testing/layer-fixture.ts
src/agent-host/testing/workspace-load.ts
tools/fake-agent/agent.ts
```

Run a preflight in the candidate directory. Use separate files for every attempt.

```sh
set -euo pipefail
export TUTTI_TEST_LAYERFS_BIN=/absolute/path/to/bin/layerfs
out=$(mktemp -d /tmp/tutti-measure.XXXXXXXX)
planner=$PWD/tools/testing/workspace-benchmark.mjs
node "$planner" plan 20 > "$out/plan.jsonl"
export TUTTI_WORKSPACE_BENCH='local/1/source,worktree/1/source,layerfs/1/source'
pnpm exec vitest run --maxWorkers=1 src/agent-host/integration/workspace-load.test.ts \
  > "$out/preflight.log" 2>&1
grep '^TUTTI_WORKSPACE_MEASURE ' "$out/preflight.log" > "$out/preflight.jsonl"
node "$planner" check "$out/preflight.jsonl"
```

For each line of `plan.jsonl` in file order, set `block`, `order`, `variant` and `cases` to that row's values. Select the baseline directory for `old` and the candidate for `new`. From that directory, in its own resource-limited scope, run the following. Keep the absolute paths to `planner` and `out` from the previous step. Wall clock time includes periods waiting for a clean daemon shutdown between groups.

```sh
id=$(printf '%03d-%d' "$block" "$order")
export TUTTI_WORKSPACE_BENCH="$cases"
pnpm exec vitest run --maxWorkers=1 src/agent-host/integration/workspace-load.test.ts \
  > "$out/$id.log" 2>&1
grep '^TUTTI_WORKSPACE_MEASURE ' "$out/$id.log" > "$out/$id.raw"
node "$planner" check "$out/$id.raw"
node "$planner" collect "$block" "$order" "$out/$id.raw" > "$out/$id.jsonl"
```

Keep the original logs and disposition of every failed or interrupted attempt. Inspect the scoped processes, workspace list and mount table before cleaning up. Never recursively remove a directory with a possible live mount. Resume with a fresh group in the same scheduled slot. Do not substitute a faster attempt for a valid observation.

Combine the accepted rows in numeric block and order sequence. The report rejects missing, extra, duplicate or reordered jobs and inconsistent fixture hashes.

```sh
cat "$out"/[0-9][0-9][0-9]-[123].jsonl > "$out/all.jsonl"
node "$planner" report "$out/all.jsonl" 20 > "$out/report.json"
sha256sum "$out"/{plan.jsonl,all.jsonl,report.json}
```

## Reading the numbers

- **Unit of replication** is one complete cohort of concurrent sessions. Twenty blocks give 20 fresh and 20 reuse observations per combination, 520 groups, 1,040 cohorts and 3,680 session launches. The median averages the two center observations for even counts. P95 is the nearest rank at `ceil(0.95 × n)`. Missing counters remain null and are excluded only from their own statistic. At fewer than 20 samples inspect the individual values.
- **End-to-end host time** (`fromHostMs`) adds the measured host setup, verification and approved object preparation for the first cohort to its time through the last first passing test. It excludes generating the synthetic repo, building Tutti, installing the CLI and running the test harness itself. Reuse starts with an initialized host. `successMs` starts at the concurrent creation calls. `withSetupMs` includes verification and cache preparation without host initialization. Phase durations can overlap, so the report uses the longest individual call for each phase. Do not sum the phase medians.
- **Progress** uses the same monotonic origin for all sessions in a cohort. `commandAt` records when the ACP callback starts the command and `pwdAt` its completion. `createdAt` records receipt of a session creation response. The command and response can arrive in either order. Both must precede `readyAt`. `updatedAt` covers the additional header scan and incremental test. Save, pause and reopen have separate clocks. Reopen includes verifying the executable and the edited source. Worktree close leaves the directory present. LayerFS suspend unmounts it.
- **Disk growth** uses `du --one-file-system --summarize --block-size=1` on the isolated data tree. Measure each cohort against its own starting allocation. This counts allocated blocks including the store and host state. It excludes logical file sizes in other mounted filesystems. `allocatedWithProbeBytes` includes first verification growth. Report host initialization, source Git objects, store, cache object, suspended and reopened sizes separately. The components overlap the total.
- **Concurrent state writes** can rename a temporary file during a directory scan. For the live host root only, discard the entire failed scan if the only error is a missing `state/*.json.tmp` and its final JSON file exists. Repeat that scan once. A second failure or any other error stops the run. The group records the temporary file names in `diskRescans`. The report counts these extra scans separately. No session, build or timed operation is repeated.
- **Shutdown** happens after the measurements. Each LayerFS group gets an empty private home. Once all views are unmounted, the fixture verifies that the journal settled and identifies the storage worker by its own log. In this disposable home only, it requests a maintenance handoff with `store compact` to get a structured receipt before idle eviction. It requires a unique generation per close event, a closed store and no remaining write-ahead log (WAL). It then waits for both worker and daemon to exit naturally and checks the final journal size, store leases, mount table and receipts again. Only a successful cleanup emits a measurement. The report counts verified closures and rejects a mix of records with and without closure evidence.
- **CPU and memory** cover session launch through the incremental test and the explicit checkpoint, before suspend. CPU is the cgroup usage delta, summed across CPUs. Memory is sampled about every 100 ms. Cgroup memory includes file cache. Summed RSS may double-count shared mappings or miss brief peaks. Worker procfs counters are separate from cgroup device counters and cannot establish whole-machine disk I/O.
- **Correctness** takes priority over speed. The test checks separate paths, one user message per session, unchanged source HEAD and status for isolated work, compilation results, checkpoint identity, recovery and clean unmounts. Disabled groups must have zero LayerFS capability calls, CLI launches, store directories or new index files. Startup still checks for an existing recovery index.
