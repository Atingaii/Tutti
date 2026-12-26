import { execFile } from 'node:child_process'
import { mkdir } from 'node:fs/promises'
import path from 'node:path'
import { promisify } from 'node:util'
import { afterEach, beforeEach, expect, it } from 'vitest'
import { startTestHost, type TestHost } from '../testing/harness'
import { tempFolder } from '../testing/temp'

let host: TestHost
let window: ReturnType<TestHost['connect']>
let app: string
let lib: string
let docs: string

beforeEach(async () => {
  host = await startTestHost({ userDataPath: await tempFolder('tutti-shared-') })
  window = host.connect()
  app = host.project
  lib = path.join(path.dirname(app), 'lib')
  docs = path.join(path.dirname(app), 'docs')
  await mkdir(lib)
  await mkdir(docs)
  await promisify(execFile)('git', ['init', '-q', lib])
  await window.request('projects.add', { path: app })
  await window.request('projects.update', { path: app, folders: [app, lib] })
})

afterEach(() => host.stop())

it('keeps separate folder snapshots when a linked repository becomes a project', async () => {
  const create = { agentId: 'fake-agent' as const, projectPath: lib }
  const first = await window.request('sessions.create', create)
  expect(first.projectOwner).toBe(app)
  expect((await window.request('projects.add', { path: lib })).path).toBe(lib)
  await window.request('projects.update', { path: lib, folders: [lib, docs] })
  const own = await window.request('sessions.create', create)
  expect(own.projectOwner).toBeUndefined()
  expect(own.folders?.slice().sort()).toEqual([lib, docs].sort())
  const linked = await window.request('sessions.create', { ...create, projectOwner: app })
  expect(linked.projectOwner).toBe(app)
  expect(linked.folders?.slice().sort()).toEqual([app, lib].sort())
  await window.request('projects.remove', { path: app })
  const left = await window.request('sessions.list', {})
  expect(left.map((session) => session.id)).toEqual([own.id])
  expect(left[0]?.folders?.slice().sort()).toEqual([lib, docs].sort())
})

it('isolates prepared sessions and deletion when projects link to each other', async () => {
  await window.request('projects.add', { path: lib })
  await window.request('projects.update', { path: lib, folders: [lib, app, docs] })
  const create = { agentId: 'fake-agent' as const, projectPath: lib }
  const prepared = await window.request('sessions.prepare', { ...create, projectOwner: app })
  expect(prepared.folders?.slice().sort()).toEqual([app, lib].sort())
  const own = await window.request('sessions.create', { ...create, preparedId: prepared.id })
  expect(own.id).not.toBe(prepared.id)
  expect(own.projectOwner).toBeUndefined()
  const linked = await window.request('sessions.create', {
    ...create,
    projectOwner: app,
    preparedId: prepared.id,
  })
  expect(linked.id).toBe(prepared.id)
  expect(linked.projectOwner).toBe(app)
  await window.request('projects.remove', { path: lib })
  expect((await window.request('sessions.list', {})).map((session) => session.id)).toEqual([
    linked.id,
  ])
})

it('does not adopt an unlinked folder or apply the requested owner to other roots', async () => {
  await window.request('projects.add', { path: lib })
  await window.request('projects.add', { path: docs })
  const create = { agentId: 'fake-agent' as const, projectPath: lib, projectOwner: app }
  const prepared = await window.request('sessions.prepare', create)
  const unrelated = await window.request('sessions.create', {
    ...create,
    projectPath: docs,
    preparedId: prepared.id,
  })
  expect(unrelated).toMatchObject({ projectPath: docs })
  expect(unrelated.projectOwner).toBeUndefined()
  expect(unrelated.folders).toBeUndefined()
  await window.request('projects.update', { path: app, folders: [app] })
  const started = await window.request('sessions.create', { ...create, preparedId: prepared.id })
  expect(started.id).not.toBe(prepared.id)
  expect(started.projectOwner).toBeUndefined()
  expect(started.folders).toBeUndefined()
})

it('limits worktree repository selection to the project the folder was chosen in', async () => {
  const git = promisify(execFile)
  for (const repo of [lib, docs]) {
    await git('git', ['init', '-q', '-b', 'main', repo])
    await git('git', [
      '-C',
      repo,
      '-c',
      'user.name=Test',
      '-c',
      'user.email=test@example.test',
      'commit',
      '--allow-empty',
      '-qm',
      'initial',
    ])
  }
  await window.request('projects.add', { path: lib })
  await window.request('projects.update', { path: lib, folders: [lib, docs] })
  const create = { agentId: 'fake-agent' as const, projectPath: lib, projectOwner: app }
  await expect(
    window.request('sessions.create', {
      ...create,
      worktree: { base: 'HEAD', repositories: [docs] },
    }),
  ).rejects.toMatchObject({ code: 'invalid_params' })
  const started = await window.request('sessions.create', {
    ...create,
    worktree: { base: 'HEAD', repositories: [lib] },
  })
  expect(started.projectOwner).toBe(app)
  expect(started.folders).toBeUndefined()
  expect(started.worktree?.repositories?.map(({ repo }) => repo)).toEqual([lib])
})

it('preserves the saved owner and snapshot after a restart and an unlink', async () => {
  await window.request('projects.add', { path: lib })
  await window.request('projects.update', { path: lib, folders: [lib, docs] })
  const linked = await window.request('sessions.create', {
    agentId: 'fake-agent',
    projectPath: lib,
    projectOwner: app,
  })
  const userDataPath = host.dir
  await host.stop()
  host = await startTestHost({ userDataPath })
  window = host.connect()
  const projects = await window.request('projects.list', undefined)
  expect(projects.find((p) => p.path === app)?.folders).toEqual([app, lib])
  expect(projects.find((p) => p.path === lib)?.folders).toEqual([lib, docs])
  await window.request('projects.update', { path: app, folders: [app] })
  const sessions = await window.request('sessions.list', {})
  expect(sessions.find((s) => s.id === linked.id)).toMatchObject({
    projectOwner: app,
    projectPath: lib,
    folders: linked.folders,
  })
})

it('does not inherit a removed sibling through a prepared session', async () => {
  await window.request('projects.update', { path: app, folders: [app, lib, docs] })
  const create = { agentId: 'fake-agent' as const, projectPath: lib, projectOwner: app }
  const prepared = await window.request('sessions.prepare', create)
  expect(prepared.folders).toContain(docs)
  await window.request('projects.update', { path: app, folders: [app, lib] })
  const started = await window.request('sessions.create', { ...create, preparedId: prepared.id })
  expect(started.folders?.slice().sort()).toEqual([app, lib].sort())
})
