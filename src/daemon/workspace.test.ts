import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { expect, test } from 'vitest'
import { UPDATE_RESUME_FILE } from '@shared/update-resume'
import { consumeUpdateResume, waitForWorkspaceUpdate } from '../agent-host/update-resume'
import { workspaceRestartSessions } from './workspace-idle'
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
