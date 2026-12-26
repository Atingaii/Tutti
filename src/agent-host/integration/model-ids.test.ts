import { createServer } from 'node:http'
import { expect, it, onTestFinished } from 'vitest'
import { encodeProviderModelChoice } from '@shared/agent-providers'
import { agentOptionsFile } from '../agent-options'
import { agentProvidersFile } from '../storage'
import { FakeAppServer } from '../testing/fake-app-server'
import { startTestHost } from '../testing/harness'
import { tempFolder } from '../testing/temp'

const alias = 'claude-fable-5-dd-o4-tpg'
const real = 'gpt-4o'

it('updates stored choices only for the gateway that confirmed the real model id', async () => {
  const gateway = createServer((_request, response) => {
    response.setHeader('content-type', 'application/json')
    response.end(JSON.stringify({ data: [{ id: real }], has_more: false }))
  })
  await new Promise<void>((resolve) => gateway.listen(0, '127.0.0.1', resolve))
  onTestFinished(() => new Promise<void>((resolve) => gateway.close(() => resolve())))
  const address = gateway.address()
  if (!address || typeof address === 'string') throw new Error('Missing gateway port')
  const userDataPath = await tempFolder('tutti-model-ids-')
  const before = encodeProviderModelChoice('gateway', alias)
  const after = encodeProviderModelChoice('gateway', real)
  const unrelated = encodeProviderModelChoice('other', alias)
  const saved = agentOptionsFile(userDataPath, () => {})
  saved.save({
    version: 1,
    agents: {
      codex: {
        agentId: 'codex',
        config: [],
        levels: {},
        remembered: {},
        rememberedEfforts: { [after]: 'high', [before]: 'low', [unrelated]: 'medium' },
        observedAt: 1,
      },
    },
  })
  await saved.flush()
  const host = await startTestHost({ userDataPath, fakeAppServer: new FakeAppServer() })
  onTestFinished(() => host.stop())
  const window = host.connect()
  await window.request('projects.add', { path: host.project })
  const create = (name: string) =>
    window.request('providers.create', {
      name,
      endpoints: { responses: `http://127.0.0.1:${address.port}` },
      authKind: 'none',
      models: [{ id: alias, contextWindow: null, price: null, enabled: true, source: 'synced' }],
    })
  const { id: providerId } = await create('Gateway')
  const other = await create('Other')
  const agentId = 'codex'
  await window.request('agentProviders.setSelected', {
    agentId,
    selections: [
      { providerId, mainModel: alias, fastModel: alias, subagentModel: 'untouched' },
      { providerId: other.id, mainModel: alias },
    ],
  })
  await window.request('agentProviders.setDefault', {
    agentId,
    choice: { kind: 'provider', providerId, model: alias },
    officialDisabled: true,
  })
  await window.request('agents.setPinnedModels', { agentId, models: [before, unrelated, after] })
  const { id: sessionId } = await window.request('sessions.create', {
    agentId,
    projectPath: host.project,
    provider: { providerId, model: alias },
  })
  await window.request('routines.create', {
    name: 'Morning check',
    prompt: before,
    agentId,
    projectPath: host.project,
    options: [
      { id: 'model', value: before },
      { id: 'thought_level', value: 'high' },
    ],
    trigger: { kind: 'schedule', schedule: { kind: 'weekly', days: [1], time: '09:00' } },
    scope: { level: 'read', web: false },
    timeLimitMinutes: 60,
    keptRunSessions: 10,
  })
  await window.request('providers.refreshModels', { providerIds: [providerId], force: true })
  expect(await window.request('agentProviders.get', { agentId })).toMatchObject({
    bindings: [
      { providerId, mainModel: real, fastModel: real, subagentModel: 'untouched' },
      { providerId: other.id, mainModel: alias },
    ],
    defaultSelection: { providerId, model: real },
    officialDisabled: true,
  })
  expect((await window.request('sessions.open', { sessionId })).session.provider).toMatchObject({
    providerId,
    model: real,
  })
  expect((await window.request('routines.list', undefined)).routines[0]).toMatchObject({
    prompt: before,
    options: [
      { id: 'model', value: after },
      { id: 'thought_level', value: 'high' },
    ],
  })
  const options = await window.request('agents.options', undefined)
  expect(options.find((item) => item.agentId === agentId)?.pinned).toEqual([after, unrelated])
  expect((await window.request('providers.get', { providerId }))?.models).toMatchObject([
    { id: real, enabled: true },
  ])
  expect(window.events).toContainEqual({
    type: 'providers.changed',
    renamed: { providerId, models: { [alias]: real } },
  })
  await host.stop()
  const reloaded = await agentOptionsFile(userDataPath, () => {}).load()
  expect(reloaded.agents.codex?.rememberedEfforts).toEqual({
    [after]: 'high',
    [unrelated]: 'medium',
  })
  expect(reloaded.agents.codex?.pinned).toEqual([after, unrelated])
  const bindings = await agentProvidersFile(userDataPath, () => {}).load()
  expect(bindings.agents.codex?.defaultSelection).toMatchObject({ providerId, model: real })
}, 60_000)
