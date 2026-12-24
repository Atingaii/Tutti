import { expect, it } from 'vitest'
import type { DaemonStatus } from './control'
import { confirmDaemonRestart, type RestartGuardDeps } from './restart-guard'
const RUNNING_DAEMON: DaemonStatus = {
  version: '0.1.85',
  pid: 2000,
  startedAt: 1_700_000_000_000,
  stopping: false,
  dataPath: '/tmp/kettu-data',
  service: true,
  key: { storage: 'file', path: '/tmp/kettu-data/key', private: true },
  hosts: {
    agent: { state: 'ready', pid: 2001, restarts: 0 },
    terminal: { state: 'ready', pid: 2002, restarts: 0 },
    remote: { state: 'ready', pid: 2003, restarts: 0 },
  },
  connectedDevices: 1,
  direct: null,
}

function restartDeps(fetchBusyWork: RestartGuardDeps['fetchBusyWork']): RestartGuardDeps {
  return {
    action: 'restart',
    force: false,
    running: RUNNING_DAEMON,
    platform: 'linux',
    callerPid: 9999,
    fetchBusyWork,
    terminal: { write: () => {}, error: () => {}, interactive: false, ask: async () => null },
  }
}

it('requires confirmation for an incomplete busy report even without known tasks', async () => {
  const deps = restartDeps(async () => ({
    sessions: [],
    terminals: [],
    systemdCgroupKill: false,
    incomplete: true,
  }))
  expect(await confirmDaemonRestart(deps)).toBe(false)
  expect(await confirmDaemonRestart({ ...deps, force: true })).toBe(true)
  deps.terminal.interactive = true
  deps.terminal.ask = async () => 'yes'
  expect(await confirmDaemonRestart(deps)).toBe(true)
})

it('distinguishes probe timeout from a verified idle daemon', async () => {
  const deps = restartDeps(async () => {
    throw new Error('timeout')
  })
  expect(await confirmDaemonRestart(deps)).toBe(false)
  deps.fetchBusyWork = async () => ({ sessions: [], terminals: [], systemdCgroupKill: false })
  expect(await confirmDaemonRestart(deps)).toBe(true)
})
