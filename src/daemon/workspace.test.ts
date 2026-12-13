import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { expect, test } from 'vitest'
import { UPDATE_RESUME_FILE } from '@shared/update-resume'
import { consumeUpdateResume, waitForWorkspaceUpdate } from '../agent-host/update-resume'
import { workspaceRestartSessions } from './workspace-idle'
import { idleOpenCodeResponse, openCodeServicePid } from './workspace-opencode'
import { readWorkspaceBinding, startupWorkspaceBinding } from './workspace'

test('a migration boot is temporary and bound to the enrolled computer', async () => {
  const data = await mkdtemp(path.join(os.tmpdir(), 'tutti-trial-'))
  try {
    const file = path.join(data, 'remote', 'workspace.json')
    const binding = {
      origin: 'https://old.test',
      familyId: 'family',
      accountId: 'owner',
      relayId: 'a'.repeat(26),
    }
    await mkdir(path.dirname(file))
    await writeFile(file, JSON.stringify(binding))
    const trial = {
      from: binding.origin,
      to: 'https://new.test',
      expires: Date.now() + 60000,
      familyId: binding.familyId,
    }
    await writeFile(file + '.trial', JSON.stringify(trial))
    expect(await startupWorkspaceBinding(data)).toEqual({ ...binding, origin: trial.to })
    expect(await readWorkspaceBinding(data)).toEqual(binding)
    expect(await startupWorkspaceBinding(data)).toEqual(binding)
    for (const override of [
      { familyId: 'other' },
      { expires: 0 },
      { to: 'http://new.test' },
      { from: trial.to },
    ]) {
      await writeFile(file + '.trial', JSON.stringify({ ...trial, ...override }))
      expect(await startupWorkspaceBinding(data)).toEqual(binding)
    }
  } finally {
    await rm(data, { recursive: true, force: true })
  }
})

test('a signed workspace restart only interrupts explicitly recoverable foreground turns', () => {
  const turn = {
    sessionId: 's',
    turnStartedAt: 123,
    agentId: 'codex' as const,
    title: null,
    background: null,
    canResumeAfterUpdate: true,
  }
  const work = { sessions: [turn], terminals: [], systemdCgroupKill: true, incomplete: false }
  expect(workspaceRestartSessions(work, false)).toBeNull()
  expect(workspaceRestartSessions(work, true)).toEqual([
    { sessionId: 's', startedAt: 123, waitingForUser: false },
  ])
  expect(workspaceRestartSessions({ ...work, sessions: [] }, false)).toEqual([])
  expect(workspaceRestartSessions({ ...work, incomplete: true }, true)).toBeNull()
  expect(
    workspaceRestartSessions(
      {
        ...work,
        sessions: [turn, { ...turn, sessionId: 'other', canResumeAfterUpdate: undefined }],
      },
      true,
    ),
  ).toBeNull()
  expect(
    workspaceRestartSessions({ ...work, sessions: [{ ...turn, turnStartedAt: null }] }, true),
  ).toBeNull()
  expect(
    workspaceRestartSessions(
      { ...work, terminals: [{ id: 'pty', title: 'build', projectPath: '/repo' }] },
      true,
    ),
  ).toBeNull()
})

test('only the sole detached OpenCode service can be checked before an update', () => {
  const terminal = {
    id: 'cgroup:89360',
    pid: 89360,
    projectPath: '',
    title: 'opencode.exe serve --service',
    background: true,
  }
  const work = { sessions: [], terminals: [terminal], incomplete: false, systemdCgroupKill: true }
  expect(openCodeServicePid(work)).toBe(89360)
  expect(workspaceRestartSessions(work, true)).toBeNull()
  expect(openCodeServicePid({ ...work, incomplete: true })).toBeNull()
  expect(openCodeServicePid({ ...work, incomplete: undefined })).toBeNull()
  expect(openCodeServicePid({ ...work, systemdCgroupKill: false })).toBeNull()
  expect(openCodeServicePid({ ...work, terminals: [terminal, terminal] })).toBeNull()
  expect(
    openCodeServicePid({
      ...work,
      sessions: [
        { sessionId: 's', agentId: 'opencode', title: null, turnStartedAt: 1, background: null },
      ],
    }),
  ).toBeNull()
  for (const override of [
    { pid: 1 },
    { id: 'pty' },
    { background: false },
    { title: 'opencode serve' },
    { title: 'opencode serve --stdio' },
    { title: 'opencode serve --service --port 9000' },
    { title: 'other serve --service' },
  ]) {
    expect(openCodeServicePid({ ...work, terminals: [{ ...terminal, ...override }] })).toBeNull()
  }
  expect(
    openCodeServicePid({
      ...work,
      terminals: [{ ...terminal, title: 'opencode serve --service' }],
    }),
  ).toBe(89360)
})

test('an unknown, partial or active OpenCode response never authorizes stopping the service', () => {
  expect(idleOpenCodeResponse('{"data":{}}')).toBe(true)
  for (const response of [
    '',
    'null',
    '[]',
    '{}',
    '{"data":null}',
    '{"data":[]}',
    '{"data":{"ses_live":{}}}',
    '{"data":{},"error":"not connected"}',
    '{"data":',
  ]) {
    expect(idleOpenCodeResponse(response)).toBe(false)
  }
})

test('the one-shot handoff requires a fresh, unambiguous turn and the committed release', async () => {
  const root = await mkdtemp(path.join(os.tmpdir(), 'tutti-upgrade-'))
  try {
    const data = path.join(root, 'data')
    await mkdir(data)
    const ticket = path.join(data, UPDATE_RESUME_FILE)
    const now = Date.now()
    const turn = { sessionId: 'live', startedAt: now - 60_000, waitingForUser: false }
    const plan = {
      version: 1 as const,
      createdAt: now,
      fromVersion: '41',
      workspaceRevision: 42,
      sessions: [turn],
    }
    for (const sessions of [
      [turn, turn],
      [{ ...turn, startedAt: undefined }],
      [{ ...turn, waitingForUser: true }],
      [{ ...turn, waitingBackground: true }],
    ]) {
      await writeFile(ticket, JSON.stringify({ ...plan, sessions }))
      expect(await consumeUpdateResume(data)).toBeNull()
    }
    await writeFile(ticket, JSON.stringify(plan))
    expect(await consumeUpdateResume(data)).toEqual(plan)
    expect(await consumeUpdateResume(data)).toBeNull()
    await writeFile(path.join(root, 'update-trust'), 'test-key\n43\n')
    expect(await waitForWorkspaceUpdate(data, plan)).toBe(false)
    await writeFile(path.join(root, 'update-trust'), 'test-key\n42\n')
    expect(await waitForWorkspaceUpdate(data, { ...plan, createdAt: now - 180_000 })).toBe(false)
    expect(await waitForWorkspaceUpdate(data, plan)).toBe(true)
  } finally {
    await rm(root, { recursive: true, force: true })
  }
})

test('update plans reject ambiguous turns and can stop a verified idle service beside resumable work', () => {
  const turn = {
    sessionId: 's',
    agentId: 'codex' as const,
    turnStartedAt: 123,
    title: null,
    background: null,
    canResumeAfterUpdate: true,
  }
  const work = { sessions: [turn], terminals: [], systemdCgroupKill: true, incomplete: false }
  expect(workspaceRestartSessions({ ...work, sessions: [turn, turn] }, true)).toBeNull()
  expect(
    workspaceRestartSessions({ ...work, sessions: [{ ...turn, turnStartedAt: -1 }] }, true),
  ).toBeNull()
  const service = {
    id: 'cgroup:658',
    title: 'opencode serve --service',
    projectPath: '',
    pid: 658,
    background: true,
  }
  const active = { ...work, terminals: [service] }
  expect(openCodeServicePid(active, true)).toBe(658)
  expect(openCodeServicePid(active)).toBeNull()
  expect(
    openCodeServicePid({ ...active, sessions: [{ ...turn, agentId: 'opencode' }] }, true),
  ).toBeNull()
  expect(
    openCodeServicePid({ ...active, sessions: [{ ...turn, canResumeAfterUpdate: false }] }, true),
  ).toBeNull()
})
