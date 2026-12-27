import assert from 'node:assert/strict'
import { mkdir, mkdtemp, realpath, rm, writeFile } from 'node:fs/promises'
import { registerHooks } from 'node:module'
import { tmpdir } from 'node:os'
import { extname, join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'

const source = new URL('../../src/', import.meta.url)
const hooks = registerHooks({
  resolve(specifier, context, next) {
    const alias = specifier.startsWith('@shared/')
    const relative = specifier.startsWith('.') && context.parentURL?.endsWith('.ts')
    if (specifier.startsWith('semver/') && !extname(specifier))
      return next(specifier + '.js', context)
    if (!alias && !relative) return next(specifier, context)
    const base = alias ? new URL(specifier.slice(1), source).href : specifier
    if (extname(specifier)) return next(base, context)
    try {
      return next(base + '.ts', context)
    } catch (error) {
      if (error.code !== 'ERR_MODULE_NOT_FOUND') throw error
      return next(base + '/index.ts', context)
    }
  },
  load(url, context, next) {
    return url.startsWith(source.href) && url.endsWith('.json')
      ? next(url, { ...context, importAttributes: { type: 'json' } })
      : next(url, context)
  },
})
const { BotManager } = await import(new URL('agent-host/bots/manager.ts', source))
const { recordBotResult, recheckBotResult } = await import(
  new URL('agent-host/bots/work-proof.ts', source)
)
const { botTaskIdOf } = await import(new URL('shared/bots.ts', source))
hooks.deregister()

const opening = {
  live: 'Check the existing rollback procedure in Live Harbor without editing it.',
  preview: 'Write a rehearsal note for Preview Harbor. Keep the legacy clients working.',
  discussion: 'Separately, what would a public harbor launch party cost?',
}
const correction = 'For the second item, rehearse on Ubuntu only. Do not deploy.'
const material = { kind: 'file', path: 'rehearsal.txt', role: 'final' }
const criterion = { text: 'Write the verified rehearsal procedure', evidence: 'rehearsal-check' }

async function replay(home) {
  const live = join(home, 'live', 'Harbor')
  const preview = join(home, 'preview', 'Harbor')
  const archive = join(home, 'archive')
  await Promise.all([live, preview, archive].map((path) => mkdir(path, { recursive: true })))

  let now = Date.UTC(2025, 5, 16, 10)
  const tick = () => (now += 1000)
  const sessions = new Map()
  const workers = []
  const messages = []
  const followUps = new Map()
  const prompts = []
  const notices = []
  const receiptCards = new Map()
  const receiptReads = []
  const assetStore = {
    get: () => assert.fail('This replay reports a project file'),
    content: () => assert.fail('This replay reports a project file'),
  }
  let turn
  let handoffCards = 0
  let loseLiveReceipt = true
  let receiptsReachable = false

  function recordMessage(sessionId, role, text) {
    const message = { id: `message-${messages.length + 1}`, sessionId, role, text, at: tick() }
    messages.push(message)
    return message
  }

  const workerFiles = {
    botRefOf: (id) => sessions.get(id)?.bot ?? null,
    summary: (id) => {
      const { bot, projectPath } = sessions.get(id)
      return { id, bot, projectPath, origin: 'bot_work' }
    },
    sessionFolder: (id) => sessions.get(id)?.projectPath ?? null,
  }
  const bridge = {
    createMainSession: async ({ bot, title }) => {
      const sessionId = 'owner-chat'
      assert.equal(sessions.has(sessionId), false)
      sessions.set(sessionId, { botId: bot.id, title, status: 'ready' })
      return { sessionId }
    },
    createWorkSession: async ({ bot, projectPath, agentId, level, title, prompt }) => {
      const id = `worker-${workers.length + 1}`
      const work = { id, bot, projectPath, agentId, level, title, status: 'running', prompt }
      sessions.set(id, work)
      workers.push(work)
      if (projectPath === live && loseLiveReceipt) {
        loseLiveReceipt = false
        throw new Error('Injected loss: worker started but its launch reply did not arrive')
      }
      return { sessionId: id, branch: null }
    },
    sendMessage: async (sessionId, content, options) => {
      const text = content.map((entry) => entry.text ?? '').join('\n')
      if (sessionId === 'owner-chat' && !options?.from && !options?.kettu) {
        const { id: messageId } = recordMessage(sessionId, 'user', text)
        turn = { sessionId, messageId, text }
      } else if (sessions.get(sessionId)?.bot) {
        followUps.set(sessionId, [...(followUps.get(sessionId) ?? []), text])
        sessions.get(sessionId).status = 'running'
      }
    },
    ownerInput: (id) => (turn?.sessionId === id ? turn : undefined),
    readBotMessages: async (id, anchor) => {
      const thread = messages.filter((msg) => msg.sessionId === id)
      const start = thread.findIndex((msg) => msg.id === anchor)
      return start === -1 ? [] : thread.slice(start, start + 3)
    },
    chatSessionState: (id, botId) => {
      const session = sessions.get(id)
      return session?.botId === botId ? (session.archived ? 'archived' : 'active') : 'missing'
    },
    hasActiveMainSession: (id, botId) => bridge.chatSessionState(id, botId) === 'active',
    isBotMainNonEmpty: (id) => messages.some((msg) => msg.sessionId === id),
    sessionTitle: (id) => sessions.get(id)?.title ?? null,
    isSessionRunning: (id) => sessions.get(id)?.status === 'running',
    workState: (id) => {
      const session = sessions.get(id)
      return session?.bot
        ? {
            status: session.status,
            permissionCount: 0,
            error: null,
            workPending: session.status === 'running',
            lastTurnEndedAt: session.endedAt ?? null,
          }
        : null
    },
    readBotReceipt: async (query) => {
      if (!receiptsReachable) return null
      receiptReads.push(query)
      const work = workers.find(
        (entry) =>
          entry.bot.requestId === query.requestId &&
          entry.bot.botId === query.botId &&
          entry.projectPath === query.project &&
          entry.agentId === query.agentId,
      )
      return work ? { ...query, sessionId: work.id, branch: null } : null
    },
    readBotProof: async ({ sessionId }) => sessions.get(sessionId)?.proof ?? null,
    readBotResult: (batch, key) => recheckBotResult(workerFiles, assetStore, batch, null, key),
    readLatestReply: async (id) => sessions.get(id)?.reply ?? null,
    archiveSession: async (id) => {
      sessions.get(id).archived = true
    },
    deleteSession: async (id) => {
      sessions.delete(id)
    },
    countBotWorkSessions: (id) => workers.filter((work) => work.bot.botId === id).length,
    addNotice: (id, notice) => notices.push({ sessionId: id, ...notice }),
    upsertReceiptJob: (chatSessionId, _botId, card) =>
      receiptCards.set(card.requestId, { chatSessionId, ...card }),
    addHandoffEntry: () => `handoff-card-${++handoffCards}`,
    updateHandoffEntry: () => {},
  }
  function openManager() {
    return new BotManager({
      userDataPath: join(home, 'tutti'),
      platform: process.platform,
      homeDir: home,
      hostName: () => 'Replay computer',
      settings: () => ({
        locale: 'en',
        agents: {},
        addedAgents: [],
        disabledAgents: [],
        mcp: { kettu: { off: [] } },
        startModes: {},
        bots: { maxConcurrent: 6, allowAgentHandoff: true },
        defaultAgent: 'codex',
      }),
      projects: () =>
        [
          [live, 'Harbor'],
          [preview, 'Harbor'],
          [archive, 'Archive'],
        ].map(([path, name]) => ({ path, name, missing: false, lastOpenedAt: now })),
      agents: () => [],
      agentOptions: (agentId) => ({
        agentId,
        config: [
          {
            id: 'model',
            name: 'Model',
            category: 'model',
            type: 'select',
            value: 'offline-fixture',
            choices: [{ name: 'Offline fixture', value: 'offline-fixture' }],
          },
        ],
      }),
      sessions: bridge,
      emit: () => {},
      log: () => {},
      now: () => now,
      reportDebounceMs: 5,
    })
  }

  let manager = openManager()
  try {
    const bot = await manager.create({
      name: 'Harbor coordinator',
      handle: 'harbor-coordinator',
      agentId: 'codex',
      roleMarkdown: 'Coordinate the Harbor rehearsal.',
      chatLevel: 'commands',
      grants: [
        { kind: 'project', hostId: null, path: live, name: 'Harbor', level: 'read' },
        { kind: 'project', hostId: null, path: preview, name: 'Harbor', level: 'commands' },
      ],
    })
    await manager.update(bot.id, { coordination: { enabled: true } })
    const startTurn = async (text) => (await manager.sendMain({ botId: bot.id, text })).sessionId
    const openingText = Object.values(opening).join('\n')
    const chat = await startTurn(openingText)
    const openingId = turn.messageId
    const itemAction = (action) => manager.items(bot.id, action, chat)
    const details = async (itemId) => (await itemAction({ kind: 'detail', itemId })).item
    const ref = (item) => ({ itemId: item.id, revision: item.revision })
    const listItems = async () => (await itemAction({ kind: 'list' })).items
    const tasks = () => manager.workOf(bot.id)
    const task = async (id) => (await tasks()).find((request) => request.id === id)
    const resolve = (orderedList) =>
      itemAction({
        kind: 'resolve',
        listId: orderedList.id,
        listRevision: orderedList.revision,
        position: 2,
      })
    const review = (action) => manager.reviewWork(bot.id, action, chat)
    const assess = (requestId, acceptance) => ({
      kind: 'assess',
      requestId,
      revision: acceptance.revision,
      version: acceptance.proof.version,
      findings: acceptance.criteria.map(({ id }) => ({
        criterionId: id,
        outcome: 'passed',
        evidenceRefs: [acceptance.proof.evidence[0].id],
        reason: 'The fixture verified the rehearsal output.',
      })),
    })
    const finish = async (id, reply) => {
      const worker = sessions.get(id)
      Object.assign(worker, { status: 'ready', endedAt: tick(), reply })
      await manager.onLocalSessionUpdate({
        sessionId: id,
        status: 'ready',
        permissionCount: 0,
        lastTurnEndedAt: worker.endedAt,
        lastTurnReason: 'end_turn',
      })
    }
    const reportFile = async (request, version, text) => {
      await writeFile(join(preview, material.path), text)
      const draft = {
        summary: text.trim(),
        checks: [{ name: criterion.evidence, ok: true }],
        checksMs: null,
        rule: null,
        steps: [],
        materials: [material],
      }
      await manager.reportDelivery(request.sessionId, draft, (revision, at) =>
        recordBotResult(workerFiles, assetStore, request.sessionId, null, draft, revision, at),
      )
      const worker = sessions.get(request.sessionId)
      worker.proof = {
        requestId: worker.bot.requestId,
        sessionId: worker.id,
        project: worker.projectPath,
        hostId: null,
        version,
        evidence: [
          {
            id: `proof-${version}`,
            entryId: `check-${version}`,
            method: 'command',
            outcome: 'passed',
            label: criterion.evidence,
            version,
            at: tick(),
          },
        ],
      }
      await finish(request.sessionId, draft.summary)
      return (
        await review({
          kind: 'recheck',
          requestId: request.id,
          revision: (await task(request.id)).acceptance.revision,
        })
      ).acceptance
    }
    const result = async (requestId, revision) =>
      (await review({ kind: 'result', requestId, revision, materialKey: material.path })).delivery
        .results[0]

    const targets = (await manager.listTargetsForBot(bot.id)).authorized.flatMap(
      ({ projects }) => projects,
    )
    assert.deepEqual(
      targets
        .filter(({ name }) => name === 'Harbor')
        .map(({ path }) => path)
        .sort(),
      [live, preview].sort(),
    )
    assert.equal(
      targets.some(({ path }) => path === archive),
      false,
    )
    const present = await listItems()
    assert.equal(present.length, 0)
    const liveItem = (await itemAction({ kind: 'create', title: 'Harbor rollout' })).item
    const previewItem = (await itemAction({ kind: 'create', title: 'Harbor rollout' })).item
    const job = (projectPath, actionId, item, quote, level, doneWhen) => ({
      botId: bot.id,
      targetHostId: null,
      projectPath,
      actionId,
      sourceEvent: openingId,
      title: 'Harbor rollout',
      prompt: quote,
      source: { kind: 'main', sessionId: chat },
      itemId: item.id,
      itemRevision: item.revision,
      acceptance: {
        message_id: openingId,
        source_quotes: [quote],
        done_when: [doneWhen],
      },
      level,
    })
    const liveJob = job(live, 'inspect-live', liveItem, opening.live, 'read', {
      text: 'Find the existing rollback command',
      evidence: 'rollback document',
    })
    const previewJob = job(
      preview,
      'write-rehearsal',
      previewItem,
      opening.preview,
      'commands',
      criterion,
    )
    const [previewTask, repeated] = await Promise.all([
      manager.dispatch(previewJob),
      manager.dispatch(previewJob),
    ])
    assert.equal(repeated.id, previewTask.id)
    const liveUnknown = await manager.dispatch(liveJob)
    assert.equal(liveUnknown.launch, 'unknown')
    assert.equal(liveUnknown.sessionId, null)
    await assert.rejects(() => manager.retryPending(liveUnknown.id), { code: 'conflict' })
    assert.equal((await manager.dispatch(liveJob)).id, liveUnknown.id)
    assert.equal(workers.length, 2)

    const denied = await manager.dispatchAsking(
      {
        ...previewJob,
        actionId: 'edit-archive',
        projectPath: archive,
        prompt: 'Write to the ungranted archive.',
      },
      chat,
      async (target) => {
        prompts.push(target)
        return {
          kind: 'not_granted',
          message: 'The owner declined Archive access.',
          waiting: false,
        }
      },
    )
    assert.equal(denied.ok, false)
    assert.match(denied.error, /declined Archive access/)
    assert.deepEqual(prompts, [{ hostId: null, projectPath: archive }])

    const entries = [ref(await details(liveItem.id)), ref(await details(previewItem.id))]
    const shown = await itemAction({ kind: 'publish', items: entries })
    const unsent = await itemAction({ kind: 'publish', items: entries.toReversed() })
    recordMessage(
      chat,
      'assistant',
      `${shown.display}\n\nA launch party depends on venue and guest count. Let's keep that as a discussion.`,
    )
    const firstProof = await reportFile(previewTask, 'v1', 'Default rehearsal procedure.\n')
    const oldClaim = assess(previewTask.id, firstProof)
    assert.equal((await review(oldClaim)).acceptance.state, 'passed')
    const firstResult = await result(previewTask.id, 1)
    assert.equal(firstResult.preview.text, 'Default rehearsal procedure.\n')

    await manager.dispose()
    now += 24 * 60 * 60 * 1000
    receiptsReachable = true
    manager = openManager()
    await manager.load()
    assert.equal((await manager.dispatch(previewJob)).id, previewTask.id)
    assert.equal((await manager.dispatch(liveJob)).id, liveUnknown.id)
    let liveTask
    for (let i = 0; i < 50; i++) {
      liveTask = await task(liveUnknown.id)
      if (liveTask.status === 'running' && liveTask.sessionId) break
      await sleep(10)
    }
    assert.equal(liveTask.status, 'running', 'The launch receipt must reconcile after restart')
    assert.equal(liveTask.sessionId, workers.find(({ projectPath }) => projectPath === live).id)
    assert.ok(
      receiptReads.some(({ requestId, project }) => requestId === liveTask.id && project === live),
    )
    await finish(liveTask.sessionId, 'Live Harbor already has a rollback procedure.')
    assert.equal((await task(liveTask.id)).status, 'delivered')
    assert.equal(receiptCards.get(liveTask.id).chatSessionId, chat)
    assert.equal(receiptCards.get(liveTask.id).status, 'delivered')
    assert.equal((await tasks()).length, 2)

    assert.equal(await startTurn(correction), chat)
    const resolved = await resolve(shown.orderedList)
    assert.equal(resolved.shownRevision, entries[1].revision)
    assert.equal(resolved.item.id, previewItem.id)
    assert.deepEqual(resolved.item.requestIds, [previewTask.id])
    assert.equal((await resolve(unsent.orderedList)).unavailable, true)
    const changed = await manager.items(bot.id, {
      kind: 'decide',
      ...ref(resolved.item),
      state: 'constraint',
      text: correction,
      messageId: turn.messageId,
      sessionId: chat,
      requestId: previewTask.id,
    })
    assert.deepEqual(changed.affectedRequestIds, [previewTask.id])
    const original = await itemAction({
      kind: 'original',
      itemId: previewItem.id,
      sessionId: chat,
      messageId: turn.messageId,
    })
    assert.ok(
      original.messages?.some(({ id, text }) => id === turn.messageId && text === correction),
    )
    const corrected = await task(previewTask.id)
    assert.ok(corrected.acceptance.revision > firstProof.revision)
    assert.equal(corrected.acceptance.proof, undefined)
    await assert.rejects(() => review(oldClaim), { code: 'conflict' })

    const continued = await manager.sendToWorkSession(previewTask.id, correction)
    assert.equal(continued.sessionId, previewTask.sessionId)
    assert.equal(botTaskIdOf(continued), botTaskIdOf(previewTask))
    assert.match(followUps.get(continued.sessionId).at(-1), /Ubuntu only\. Do not deploy\./)
    assert.equal(followUps.has(liveTask.sessionId), false)
    assert.deepEqual(
      workers.map(({ projectPath, level }) => [projectPath, level]),
      [
        [preview, 'commands'],
        [live, 'read'],
      ],
    )
    assert.match(workers[0].prompt, /Keep the legacy clients working/)
    assert.match(workers[1].prompt, /without editing it/)
    assert.doesNotMatch(workers[0].prompt, /Live Harbor|launch party/)
    assert.doesNotMatch(workers[1].prompt, /Preview Harbor|launch party/)
    assert.equal((await listItems()).length, 2)

    const updatedText = 'Ubuntu rehearsal procedure. Deployment stays off.\n'
    const secondProof = await reportFile(continued, 'v2', updatedText)
    await assert.rejects(() => review({ ...oldClaim, revision: secondProof.revision }))
    const accepted = await review(assess(previewTask.id, secondProof))
    assert.equal(accepted.acceptance.state, 'passed')
    assert.equal(accepted.acceptance.proof.version, 'v2')
    assert.equal(accepted.acceptance.proof.result.state, 'verified')
    const oldResult = await result(previewTask.id, 1)
    assert.equal(oldResult.preview, undefined)
    assert.equal(oldResult.materials[0].state, 'changed')
    const currentResult = await result(previewTask.id, 2)
    assert.equal(currentResult.requestId, previewTask.id)
    assert.equal(currentResult.sessionId, continued.sessionId)
    assert.equal(currentResult.preview.text, updatedText)

    const category = 'Compatibility'
    const view = await manager.get(bot.id)
    await manager.delegation({
      botId: bot.id,
      revision: view.delegation.revision,
      action: 'save',
      policy: {
        categories: [category],
        projects: [{ hostId: null, projectPath: preview }],
        agentId: 'codex',
        model: 'offline-fixture',
        tools: 'none',
        maxRoles: 1,
        maxConcurrent: 1,
        maxDaily: 2,
        timeLimitMinutes: 15,
      },
    })
    const specialistQuote = 'Give compatibility review of the rehearsal to a permanent specialist.'
    assert.equal(await startTurn(specialistQuote), chat)
    const item = await details(previewItem.id)
    const specialistJob = {
      category,
      responsibility: 'Review rehearsal compatibility',
      ownerQuote: specialistQuote,
      task: 'Check the rehearsal note for older clients.',
      expected: 'Identify any compatibility risks.',
      project: null,
      itemId: item.id,
      itemRevision: item.revision,
    }
    const assign = (job) => manager.assignSpecialist(bot.id, chat, job)
    const [specialist, sameJob] = await Promise.all([assign(specialistJob), assign(specialistJob)])
    assert.equal(specialist.kind, 'assigned')
    assert.deepEqual(sameJob, specialist)
    assert.equal(workers.length, 3)
    await finish(workers[2].id, 'No legacy-client incompatibility found in the fixture.')
    const followUp = 'Ask the compatibility specialist to check Ubuntu again.'
    assert.equal(await startTurn(followUp), chat)
    const reused = await assign({
      ...specialistJob,
      ownerQuote: followUp,
      task: 'Check the Ubuntu note again.',
      itemRevision: (await details(previewItem.id)).revision,
    })
    assert.equal(reused.kind, 'assigned')
    assert.equal(reused.roleId, specialist.roleId)
    assert.equal(reused.botId, specialist.botId)
    assert.notEqual(reused.handoffId, specialist.handoffId)
    assert.deepEqual((await manager.get(specialist.botId)).grants, [])
    assert.equal((await manager.list()).bots.length, 2)
    assert.equal(workers.length, 4)
    assert.ok(
      workers
        .slice(2)
        .every(({ bot, level }) => bot.botId === specialist.botId && level === 'read'),
    )
    await finish(workers[3].id, 'Ubuntu compatibility confirmed in the fixture.')

    const duplicateExecutions =
      workers.length - new Set(workers.map(({ bot }) => bot.requestId)).size
    const counts = {
      workerStarts: workers.length,
      duplicateExecutions,
      continuationMessages: followUps.get(continued.sessionId).length,
      approvalPrompts: prompts.length,
      ownerChatNotices: notices.filter(({ sessionId }) => sessionId === chat).length,
    }
    assert.deepEqual(counts, {
      workerStarts: 4,
      duplicateExecutions: 0,
      continuationMessages: 1,
      approvalPrompts: 1,
      ownerChatNotices: 0,
    })
    return {
      source: 'offline-scripted-conversation',
      chat,
      taskIds: { live: botTaskIdOf(liveTask), preview: botTaskIdOf(continued) },
      sessions: { live: liveTask.sessionId, preview: continued.sessionId },
      receiptReconciled: true,
      orderedItem: resolved.item.id,
      review: {
        priorRevision: firstProof.revision,
        acceptedRevision: accepted.acceptance.revision,
        acceptedProof: accepted.acceptance.proof.version,
        resultRevision: currentResult.revision,
      },
      specialist: {
        roleId: specialist.roleId,
        handoffIds: [specialist.handoffId, reused.handoffId],
      },
      counts,
    }
  } finally {
    await manager.dispose()
  }
}

const directory = await mkdtemp(join(tmpdir(), 'tutti-bot-continuous-'))
try {
  console.log(JSON.stringify(await replay(await realpath(directory)), null, 2))
} finally {
  await rm(directory, { recursive: true, force: true })
}
