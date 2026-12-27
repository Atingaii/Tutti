# Acceptance jobs stalled the host and triggered the kernel OOM killer

## Impact on 2026-12-27 (UTC)

A user could not connect to the shared host. Web checks timed out at 12:41 and 12:43.
The kernel reported a global out-of-memory event at 12:45:50. The development service
restarted at 12:46:14. The system stayed up and the active workspace remained on
0.1.134. These observations do not establish the outage duration for every client.

## What happened

I ran an Android Gradle unit-test compilation and a TypeScript check at the same time
on the serving host. Their processes alone accounted for approximately 6.1 GiB and
3.5 GiB of anonymous resident memory, respectively, on a machine with 13.6 GiB of RAM
and no swap. Memory contention also affected the journal and service watchdogs.
CPU affinity, low scheduling priority and language heap limits left native memory,
child processes and their combined footprint unbounded.

## Recovery and prevention

The build processes stopped. SSH, the Web entry point, account and relay services,
and the development service were checked after recovery. Health checks succeeded
again at 12:46:51 and the public entry returned HTTP 200. A later check found zero
memory pressure over the preceding 60 seconds. The interrupted checks have no
passing result on this host.

Keep compilation, browser stress tests and full suites off the serving host.
Use isolated test data and cap aggregate memory and CPU for test jobs on the lab
machine. Use the [client workflow](../.github/workflows/desktop.yml) and
[iOS workflow](../.github/workflows/ios.yml) for release gates. Reuse verified
artifacts for signing and activation. Check the current service state,
`/proc/pressure/memory`, the unauthenticated workspace response and the relay
ping before and after switching a release. Stop the operation if the host is
under pressure or a probe fails.

## Verification limits

The OOM event was not replayed on a serving system. The safeguards above depend
on the operator keeping heavy jobs on isolated runners. No system-wide service
limits, swap configuration or user workloads were changed as part of recovery.
See the [acceptance report](../FINAL_ACCEPTANCE_REPORT.md) for the release checks.
