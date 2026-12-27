import { mkdtemp, rm, writeFile, mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { it, expect, afterEach } from 'vitest'
import { SpecialistLedger, roleKey, jobKey, type SpecialistRole } from './specialists'

const folders: string[] = []
async function directory() {
  const dir = await mkdtemp(join(tmpdir(), 'tutti-specialists-'))
  folders.push(dir)
  return dir
}
afterEach(async () => {
  for (const dir of folders.splice(0)) await rm(dir, { recursive: true, force: true })
})
const project = { hostId: null, projectPath: '/a' }
const role: SpecialistRole = {
  id: 'specialist-a',
  slot: roleKey('Review', project, 'Review docs'),
  botId: 'bot-2',
  creatorId: 'bot-2',
  category: 'Review',
  project,
  responsibility: 'Review docs',
  status: 'active',
  createdAt: 17,
  updatedAt: 17,
}

it('retains an independent role and job receipt after a cold start and serializes versioned edits', async () => {
  const dir = await directory()
  const book = new SpecialistLedger(dir)
  await book.load()
  const owner = 'bot-1'
  const once = jobKey(owner, 'main', 'entry-1', role.slot, 'item-1')
  expect(roleKey('  REVIEW  ', { ...project, projectName: 'Other title' }, 'Review  docs')).toBe(
    role.slot,
  )
  expect(roleKey('Review', { ...project, hostId: 'peer' }, 'Review docs')).not.toBe(role.slot)
  expect(jobKey(owner, 'main', 'entry-2', role.slot, 'item-1')).not.toBe(once)
  const edits = await Promise.allSettled(
    [1, 2].map(() => book.change(owner, 0, (draft) => draft.roles.push(role))),
  )
  expect(edits.map((r) => r.status)).toEqual(['fulfilled', 'rejected'])
  expect(book.createdBy(role.botId)).toBe(owner)
  await book.change(owner, 1, (draft) => {
    draft.jobs.push({
      id: once,
      basis: 'scope',
      owner,
      model: 'model-a',
      roleId: role.id,
      botId: role.botId,
      sessionId: 'main',
      messageId: 'entry-1',
      itemId: 'item-1',
      fingerprint: 'source',
      tools: 'none',
      minutes: 15,
      phase: 'claiming',
      handoffId: 'ho-1',
      at: 18,
    })
  })
  const restarted = new SpecialistLedger(dir)
  await restarted.load()
  expect(restarted.read(owner)).toEqual(book.read(owner))
  expect(restarted.read('another').roles).toEqual([])
  expect(restarted.forHandoff('ho-1')?.id).toBe(once)
  await restarted.change(owner, 2, (d) => {
    d.roles[0]!.status = 'revoked'
  })
  expect(restarted.createdBy(role.botId)).toBe(owner)
  expect(restarted.forHandoff('ho-1')?.phase).toBe('claiming')
})

it('does not publish an uncommitted grant and blocks writes after a damaged ledger', async () => {
  const dir = await directory()
  const book = new SpecialistLedger(dir)
  await book.load()
  await writeFile(join(dir, 'state'), 'busy')
  await expect(book.change('bot-1', 0, (d) => d.roles.push(role))).rejects.toThrow()
  expect(book.read('bot-1').revision).toBe(0)
  await rm(join(dir, 'state'))
  await mkdir(join(dir, 'state'))
  await writeFile(
    join(dir, 'state', 'bot-delegation.json'),
    JSON.stringify({ version: 1, owners: [{ botId: 'bot-1', policy: { model: 'bad' } }] }),
  )
  const damaged = new SpecialistLedger(dir)
  await damaged.load()
  expect(damaged.available).toBe(false)
  await expect(damaged.change('bot-1', 0, (d) => d.roles.push(role))).rejects.toThrow()
  expect(damaged.read('bot-1').policy).toBeNull()
})
