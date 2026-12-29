import { mkdir, mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { BOT_AVATAR_MAX_BYTES } from '@shared/bots'
import { BOT_ID_RE, BotStorage, emptyBotRuntimeState } from './storage'

describe('Bot recovery files', () => {
  let dir: string
  let store: BotStorage

  beforeEach(async () => {
    dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-bot-recovery-'))
    await mkdir(path.join(dir, 'state'))
    store = new BotStorage(dir, () => {})
  })

  afterEach(async () => {
    await rm(dir, { recursive: true, force: true })
  })

  it('never promotes a damaged room binding to a personal Bot on restart', async () => {
    const id = 'bot-room0123456789abcdefabcd'
    const folder = store.botDir(id)
    await mkdir(folder, { recursive: true })
    const bot = { id, name: 'Reviewer', handle: 'review', agentId: 'codex' }
    for (const roomOf of [
      undefined,
      null,
      {},
      { botId: id, chatId: 'chat-abcdef' },
      { botId: 'bot-abcdef', chatId: 'bad' },
    ]) {
      await writeFile(path.join(folder, 'bot.json'), JSON.stringify({ ...bot, roomOf }))
      expect(await store.loadAllBots()).toEqual([])
    }
    const roomOf = { botId: 'bot-abcdef', chatId: 'chat-abcdef' }
    await writeFile(path.join(folder, 'bot.json'), JSON.stringify({ ...bot, roomOf }))
    // A host without room support recognizes every ordinary Bot folder as personal.
    expect((await readdir(store.botsRoot)).filter((name) => BOT_ID_RE.test(name))).toEqual([])
    expect((await store.loadAllBots())[0]?.bot).toMatchObject({
      roomOf,
      grants: [],
      collab: { private: true, acceptHandoffs: false },
    })
  })

  const paused = {
    id: 'req-paused',
    botId: 'bot-abcdef',
    title: 'Verify upgrade',
    prompt: 'Check the previous release',
    projectPath: '/app',
    projectName: 'App',
    agentId: 'codex',
    status: 'paused',
    updatedAt: 1,
  }

  it('keeps assistant work out of the queues rewritten by an older host', async () => {
    const botId = 'bot-room0123456789abcdefabcd'
    await writeFile(store.requestsFile, JSON.stringify({ version: 1, requests: [paused] }))
    const [original] = await store.loadRequests()
    const child = { ...original!, id: 'req-child', botId }
    const handoff = {
      id: 'handoff-child',
      entryId: 'e:1',
      botId,
      sourceSessionId: 's1',
      prompt: 'Review.',
      phase: 'waiting_requests' as const,
      origin: 'owner' as const,
      fromBotId: paused.botId,
      title: 'Review',
      requestIds: [child.id],
      chain: [paused.botId, botId],
      createdAt: 1,
      updatedAt: 1,
    }
    await store.saveRequests([original!, child])
    await store.saveHandoffs([handoff])
    for (const file of [store.requestsFile, store.handoffsFile]) {
      expect(await readFile(file, 'utf8')).not.toContain(botId)
    }
    await writeFile(store.requestsFile, JSON.stringify({ version: 1, requests: [] }))
    await writeFile(store.handoffsFile, JSON.stringify({ version: 1, handoffs: [] }))
    const reopened = new BotStorage(dir, () => {})
    expect(await reopened.loadRequests()).toMatchObject([{ id: child.id, botId }])
    expect(await reopened.loadHandoffs()).toMatchObject([handoff])
    await reopened.saveRequests([])
    await reopened.saveHandoffs([])
    expect(await store.loadRequests()).toEqual([])
    expect(await store.loadHandoffs()).toEqual([])
  })

  it('does not create room ledgers for a personal Bot', async () => {
    await writeFile(store.requestsFile, JSON.stringify({ version: 1, requests: [paused] }))
    await store.saveRequests(await store.loadRequests())
    await store.saveHandoffs(await store.loadHandoffs())
    expect((await readdir(path.join(dir, 'state'))).sort()).toEqual([
      'bots-handoffs.json',
      'bots-requests.json',
    ])
  })

  it('rejects a duplicate request across the personal and room queues', async () => {
    const child = { ...paused, botId: 'bot-room0123456789abcdefabcd' }
    await writeFile(store.requestsFile, JSON.stringify({ version: 1, requests: [paused] }))
    const privateFile = path.join(dir, 'state', 'bots-room-requests.json')
    const data = JSON.stringify({ version: 1, requests: [child] })
    await writeFile(privateFile, data)
    await expect(store.loadRequests()).rejects.toThrow('Bot work is paused')
    await expect(store.saveRequests([])).rejects.toThrow()
    expect(await readFile(privateFile, 'utf8')).toBe(data)
  })

  it('retains resumable work when newer deliveries exceed the history limit', async () => {
    const recent = Array.from({ length: 500 }, (_, i) => ({
      ...paused,
      id: 'req-' + i,
      status: 'delivered',
      updatedAt: i + 2,
    }))
    await writeFile(
      store.requestsFile,
      JSON.stringify({ version: 1, requests: [paused, ...recent] }),
    )
    await store.saveRequests(await store.loadRequests())
    const reopened = await new BotStorage(dir, () => {}).loadRequests()
    expect(reopened.find((request) => request.id === paused.id)).toMatchObject(paused)
    expect(reopened).toHaveLength(500)
  })

  it.each([
    ['requests', JSON.stringify({ version: 1, requests: [{ ...paused, status: 'unknown' }] })],
    ['requests', ''],
    ['room-requests', JSON.stringify({ version: 1, requests: [paused] })],
    ['room-handoffs', '{"version":1,"handoffs":[{}]}'],
    [
      'room-requests',
      JSON.stringify({
        version: 1,
        requests: [],
        reports: {
          members: [
            {
              requestId: paused.id,
              botId: 'bot-room0123456789abcdefabcd',
              sessionId: 's',
              hostId: null,
              worker: null,
              phase: 'watching',
              revision: 1,
            },
          ],
        },
      }),
    ],
    ['requests', '{"version":1,"requests":['],
    ['requests', '{"version":2,"requests":[]}'],
    ['requests', '{"version":1,"requests":[{}]}'],
    ['requests', '{"version":1,"requests":[],"held":[{}]}'],
    ['requests', '{"version":1,"requests":[],"reports":{"members":[{}]}}'],
    ['handoffs', '{"version":1,"handoffs":{}}'],
    ['runtime', '{"version":1,"pendingReports":42}'],
    ['runtime', '{"version":1,"pendingReports":{"bot-abcdef":["ready",null]}}'],
    ['runtime', '{"version":1,"mainTurnQueues":{"bot-abcdef":[{"kind":"handoff_initial"}]}}'],
    ['runtime', '{"version":1,"channelReplies":{"bot-abcdef":[{}]}}'],
    ['runtime', '{"version":1,"workWaits":[{"phase":"waiting"}]}'],
    ['requests', '{"version":1,"requests":[],"reports":{"members":[],"waits":[{}]}}'],
    ['requests', '{"version":1,"requests":[],"reports":{"members":[],"rounds":{"bot-abcdef":-1}}}'],
    ['runtime', '{"version":2}'],
  ] as const)('never replaces invalid %s state with an empty queue (%#)', async (kind, text) => {
    const file = path.join(dir, 'state', 'bots-' + kind + '.json')
    await writeFile(file, text)
    const load = {
      requests: () => store.loadRequestLedger(),
      'room-requests': () => store.loadRequestLedger(),
      'room-handoffs': () => store.loadHandoffLedger(),
      handoffs: () => store.loadHandoffLedger(),
      runtime: () => store.loadRuntime(),
    }
    await expect(load[kind]()).rejects.toThrow(path.basename(file))
    await expect(store.saveRequests([])).rejects.toThrow()
    await expect(store.saveRuntime(emptyBotRuntimeState())).rejects.toThrow()
    await expect(store.saveHandoffs([])).rejects.toThrow()
    expect(await readFile(file, 'utf8')).toBe(text)
  })

  it('rejects a partially damaged work wait instead of resuming only its surviving tasks', async () => {
    const wait = {
      botId: 'bot-abcdef',
      sessionId: 'main',
      phase: 'waiting',
      revisions: { a: 1, b: 'missing' },
    }
    const damaged = JSON.stringify({ version: 1, workWaits: [wait] })
    await writeFile(store.runtimeFile, damaged)
    await expect(store.loadRuntime()).rejects.toThrow('bots-runtime.json')
    await expect(store.saveRuntime(emptyBotRuntimeState())).rejects.toThrow()
    expect(await readFile(store.runtimeFile, 'utf8')).toBe(damaged)
  })

  it('allows a first run and reads prior versions with absent optional fields', async () => {
    expect(await store.loadRequests()).toEqual([])
    expect(await store.loadHandoffs()).toEqual([])
    expect(await store.loadRuntime()).toEqual(emptyBotRuntimeState())
    await writeFile(store.requestsFile, '{"version":1,"requests":[]}')
    await writeFile(store.handoffsFile, '{"version":1,"handoffs":[]}')
    await writeFile(store.runtimeFile, '{"version":1,"unattendedRounds":{}}')
    expect(await store.loadRequests()).toEqual([])
    expect(await store.loadHandoffLedger()).toEqual({ handoffs: [], history: [] })
    expect(await store.loadRuntime()).toEqual(emptyBotRuntimeState())
  })
})

describe('Bot avatar storage', () => {
  const bot = 'bot-abcdef'
  const png = Buffer.from('89504e470d0a1a0a', 'hex')
  let dir: string
  let store: BotStorage

  beforeEach(async () => {
    dir = await mkdtemp(path.join(os.tmpdir(), 'tutti-avatar-'))
    store = new BotStorage(dir, () => {})
  })

  afterEach(async () => {
    await rm(dir, { recursive: true, force: true })
  })

  it.each([
    [png, 'png', 'image/png'],
    [Buffer.from('ffd8ffe0', 'hex'), 'jpg', 'image/jpeg'],
    [Buffer.from('RIFF0000WEBP'), 'webp', 'image/webp'],
  ] as const)('stores %o as %s even when the browser requests WebP', async (bytes, ext, mime) => {
    const data = bytes.toString('base64')
    const file = await store.saveAvatar(bot, 'image/webp', data)
    expect(file).toBe(`avatar.${ext}`)
    expect(await store.readAvatarDataUrl(bot, file)).toBe(`data:${mime};base64,${data}`)
  })

  it('rejects unsupported, truncated and oversized images before replacing a saved avatar', async () => {
    const file = await store.saveAvatar(bot, 'image/png', png.toString('base64'))
    for (const bytes of [
      Buffer.from('GIF89a'),
      Buffer.from('<svg/>'),
      Buffer.from('RIFF0000WAVE'),
      png.subarray(0, 7),
      Buffer.concat([png, Buffer.alloc(BOT_AVATAR_MAX_BYTES)]),
    ]) {
      await expect(store.saveAvatar(bot, 'image/png', bytes.toString('base64'))).rejects.toThrow()
    }
    expect(await readFile(path.join(store.botDir(bot), file))).toEqual(png)
  })

  it('leaves legacy mislabeled avatars readable without rewriting them', async () => {
    const file = 'avatar.webp'
    const folder = store.botDir(bot)
    await mkdir(folder, { recursive: true })
    await writeFile(path.join(folder, file), png)
    expect(await store.readAvatarDataUrl(bot, file)).toBe(
      `data:image/webp;base64,${png.toString('base64')}`,
    )
    expect(await readFile(path.join(folder, file))).toEqual(png)
  })
})
