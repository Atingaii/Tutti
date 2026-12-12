import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { expect, test } from 'vitest'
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
