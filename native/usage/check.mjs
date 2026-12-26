import assert from 'node:assert/strict'
import console from 'node:console'
import process from 'node:process'
import { performance } from 'node:perf_hooks'
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { subscribe } from 'node:diagnostics_channel'
import { once } from 'node:events'
import {
  appendFile,
  copyFile,
  mkdir,
  mkdtemp,
  open,
  rm,
  stat,
  utimes,
  writeFile,
} from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { basename, dirname, join, resolve } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { isMainThread, parentPort, Worker } from 'node:worker_threads'
import { zstdCompressSync } from 'node:zlib'

const from = Date.parse('2026-01-01T00:00:00Z')
const to = from + 86400000
const timestamp = new Date(from + 1000).toISOString()
const id = '00224466-7788-4900-aabb-ccddeeff0011'
const usage = { input_tokens: 300000, cached_input_tokens: 7100, output_tokens: 377 }
const entry = 'usage-worker.cjs'
const binary = 'tutti-usage-' + (process.arch === 'x64' ? 'amd64' : process.arch)
const line = (value) => JSON.stringify(value) + '\n'
const event = (type, payload, at = timestamp) => line({ timestamp: at, type, payload })
const meta = (session = id, extra = {}, at) =>
  event('session_meta', { id: session, cwd: '/sample', model: 'gpt-5.4', ...extra }, at)
const count = (n, last = usage) =>
  event('event_msg', {
    type: 'token_count',
    info: {
      total_token_usage: { input_tokens: n * usage.input_tokens, output_tokens: n * 377 },
      last_token_usage: last,
    },
  })

async function bundle(dir) {
  const { build } = await import('vite')
  await build({
    configFile: false,
    logLevel: 'error',
    resolve: { alias: { '@shared': resolve('src/shared') } },
    ssr: { noExternal: true },
    build: {
      ssr: true,
      outDir: dir,
      minify: false,
      rolldownOptions: {
        input: { 'usage-worker': resolve('src/agent-host/usage/worker.ts') },
        external: [/^node:/],
        output: { format: 'cjs', entryFileNames: '[name].cjs' },
      },
    },
  })
}

function snapshot(file, summary) {
  const db = new DatabaseSync(file, { readOnly: true })
  try {
    const rows = db.prepare('SELECT * FROM usage ORDER BY key').all()
    const cursors = db
      .prepare(
        'SELECT id,agent_id,size,CAST(mtime_ns AS TEXT) AS mtime_ns,offset,tail,state FROM cursors ORDER BY id',
      )
      .all()
    const buckets = db
      .prepare('SELECT * FROM buckets ORDER BY quarter,agent_id,model,source,project,reported')
      .all()
    const hash = createHash('sha256')
      .update(JSON.stringify({ rows, cursors, buckets, summary }))
      .digest('hex')
    return { rows: rows.length, hash, offsets: cursors.map((c) => c.offset) }
  } finally {
    db.close()
  }
}

async function scan(dir, home, agents, cancel = false) {
  const file = join(dir, 'usage.db')
  const worker = new Worker(join(dir, basename(dir) === 'typescript' ? 'reference.cjs' : entry), {
    workerData: { file },
    execArgv: ['--no-warnings', '--import', import.meta.url],
  })
  const exits = []
  let logs = 0
  worker.on('message', (r) => {
    if (r.type === 'log') logs++
    if (r.type === 'helper') exits.push(r.code)
    if (cancel && r.type === 'spawned') worker.postMessage({ op: 'cancel', id: 0 })
  })
  let request = 0
  async function call(op, args = {}) {
    worker.postMessage({ op, ...args, id: ++request })
    for (;;) {
      const [r] = await once(worker, 'message')
      if (r.id !== request) continue
      assert.equal(r.type, 'result', r.message)
      return r.value
    }
  }
  try {
    const [ready] = await once(worker, 'message')
    assert.equal(ready.type, 'ready')
    const envs = { pi: { PI_CODING_AGENT_SESSION_DIR: join(home, 'pi') } }
    const sources = Object.fromEntries(agents.map((a) => [a, 'log']))
    const start = performance.now()
    const result = await call('scan', { agents, envs, home, platform: 'linux' })
    const scanned = performance.now()
    const summary = await call('summary', { from, to, dayStarts: [from, to], sources })
    const end = performance.now()
    await call('close')
    assert.equal(logs, 0)
    assert.equal(result.cancelled, cancel)
    if (!cancel) {
      assert.deepEqual(
        result.results,
        agents.map((agentId) => ({ agentId, found: true, error: null })),
      )
      assert(summary.models.some((m) => m.cost > 0))
    }
    return { scanMs: scanned - start, totalMs: end - start, exits, ...snapshot(file, summary) }
  } finally {
    await worker.terminate()
  }
}

async function fixture(home, agent, n, text) {
  const paths = {
    codex: '.codex/sessions/rollout-2026-01-01-' + id + '.jsonl',
    'claude-code': '.claude/projects/sample/log.jsonl',
    pi: 'pi/log.jsonl',
    antigravity: '.gemini/antigravity-cli/brain/' + id + '/.system_generated/logs/transcript.jsonl',
    codebuddy: '.codebuddy/projects/log.jsonl',
    qoder: '.qoder/projects/log.jsonl',
    minimax: '.minimax/v2/sessions/sample/messages.jsonl',
  }
  const path = join(home, paths[agent])
  await mkdir(dirname(path), { recursive: true })
  const file = await open(path, 'w')
  try {
    if (agent === 'codex') await file.writeFile(meta())
    if (agent === 'pi')
      await file.writeFile(line({ type: 'session', id, timestamp, cwd: '/sample' }))
    const padding =
      agent === 'codex'
        ? event('response_item', { type: 'function_call_output', output: text })
        : line({
            timestamp,
            type: 'message',
            message: { role: 'toolResult', content: [{ type: 'text', text }] },
          })
    for (let i = 1; i <= n; i++) {
      const message = { id: String(i), model: 'claude-sonnet-4', usage, stop_reason: 'end_turn' }
      let row = line({ timestamp, type: 'assistant', sessionId: id, cwd: '/sample', message })
      if (agent === 'codex') row = count(i)
      if (agent === 'pi')
        row = line({
          timestamp,
          type: 'message',
          id: String(i),
          message: {
            role: 'assistant',
            model: 'gpt-5.4',
            usage: { input: 300000, output: 377, cacheRead: 7100, cost: { total: 0.007 } },
          },
        })
      if (agent === 'antigravity')
        row = line({ step_index: i, created_at: timestamp, model: 'gpt-5.4', ...usage })
      await file.writeFile(padding + row)
    }
  } finally {
    await file.close()
  }
  return path
}

async function compare(home, dirs, benchmark) {
  const agents = benchmark
    ? ['codex', 'pi', 'claude-code']
    : ['codex', 'pi', 'claude-code', 'codebuddy', 'minimax', 'qoder', 'antigravity']
  const n = benchmark ? 2048 : 300
  const text = (
    process.argv.includes('--ascii')
      ? 'synthetic tool response plain.'
      : 'synthetic tool response \u6587\u672c\n'
  ).repeat(1100)
  for (const agent of agents) {
    const path = await fixture(home, agent, n, text)
    const size = (await stat(path)).size
    let hash
    for (let round = 0; round < (benchmark ? 5 : 1); round++) {
      for (const dir of dirs) {
        const result = await scan(dir, home, [agent])
        hash ??= result.hash
        assert.equal(result.hash, hash, agent)
        assert.equal(result.rows, n, agent)
        assert.deepEqual(result.offsets, [size], agent)
        const usesHelper = dir === dirs[1] && agent !== 'claude-code' && agent !== 'antigravity'
        assert.deepEqual(result.exits, usesHelper ? [0] : [], agent)
        console.log(JSON.stringify({ worker: basename(dir), agent, size, ...result }))
        await rm(join(dir, 'usage.db'))
      }
    }
    await rm(path)
  }
}

async function sessionCases(home, dirs, benchmark) {
  const agents = ['deepseek', 'zcode', 'pi']
  const paths = [
    '.dsh/sessions/p/child/session.jsonl',
    '.zcode/projects/p/z.jsonl',
    'pi/usage.jsonl',
  ]
  const files = []
  const n = 1024
  const text = (
    process.argv.includes('--ascii') ? 'synthetic text line ' : 'synthetic \u6587\u672c "line"\n'
  ).repeat(900)
  const tool = line({ type: 'tool/result', data: { content: text } })
  const message = (i) =>
    line({
      type: 'message',
      timestamp,
      id: String(i),
      message: {
        role: 'assistant',
        model: 'gpt-5.4',
        content: [{ type: 'text', text }],
        usage: {
          input: 270800 + (i % 3) - 1,
          cacheRead: 1000,
          cacheWrite: 200,
          output: 42,
          reasoning: 5,
          cost: { total: i % 3 === 1 ? 0.007 : 0, totalFromProvider: i % 3 === 2 },
        },
      },
    })
  try {
    for (const path of paths) {
      const file = join(home, path)
      await mkdir(dirname(file), { recursive: true })
      files.push(await open(file, 'w'))
    }
    const [deepseek, zcode, pi] = files
    await deepseek.writeFile(
      line({ type: 'session', id, cwd: '/sample', seedLength: 1 }) +
        line({
          type: 'request/header',
          data: { header: { config: { model: 'gpt-5.4' } } },
        }).replace('request/header', 'request\\/header'),
    )
    await pi.writeFile(line({ type: 'session', id, cwd: '/sample' }))
    for (let i = 1; i <= n; i++) {
      const tokens = {
        inputTokens: 270800 + (i % 3) - 1,
        cacheReadTokens: 1000,
        cacheWriteTokens: 200,
        outputTokens: 42,
        reasoningTokens: 5,
      }
      const sample = (usage) => ({ chunk: { type: 'usage', usage } })
      const data =
        i % 2 ? { usage: tokens } : { stream: [sample({ inputTokens: 1 }), sample(tokens)] }
      await deepseek.writeFile(
        tool +
          line({ type: 'assistant/attempt', time: timestamp, seq: i, data }).replace(
            '"usage"',
            '"\\u0075sage"',
          ),
      )
      const entry =
        i % 2
          ? { role: 'assistant', model: 'gpt-5.4', token_usage: tokens }
          : { model_id: 'gpt-5.4', ...tokens }
      await zcode.writeFile(
        tool + line({ timestamp, ...entry }).replace('assistant', 'a\\u0073sistant'),
      )
      await pi.writeFile(message(i))
    }
    await pi.writeFile(
      message(n + 1).replace('synthetic', '\\qsynthetic') + message(n + 2).trimEnd(),
    )
  } finally {
    for (const file of files) await file.close()
  }
  let hash
  for (let round = 0; round < (benchmark ? 5 : 1); round++) {
    for (const dir of dirs) {
      const result = await scan(dir, home, agents)
      hash ??= result.hash
      assert.equal(result.hash, hash)
      assert.equal(result.rows, agents.length * n)
      assert.deepEqual(result.exits, dir === dirs[1] ? [0, 0, 0] : [])
      console.log(JSON.stringify({ worker: basename(dir), agents, ...result }))
      if (benchmark) await rm(join(dir, 'usage.db'))
    }
  }
  if (benchmark) return
  await appendFile(join(home, paths[2]), '\n')
  let appended
  for (const dir of dirs) {
    const result = await scan(dir, home, agents)
    appended ??= result.hash
    assert.equal(result.hash, appended)
    assert.equal(result.rows, agents.length * n + 1)
    assert.deepEqual(result.exits, [])
    await rm(join(dir, 'usage.db'))
  }
}

async function rolloutCases(home, dirs) {
  const [reference, native] = dirs
  const sessions = join(home, '.codex/sessions')
  const parent = join(sessions, `rollout-a-${id}.jsonl`)
  const fork = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
  const cutoff = '2026-01-01T00:00:02.123456789Z'
  const output = event(
    'response_item',
    { type: 'function_call_output', output: 'x'.repeat(1 << 20) },
    cutoff,
  )
  await writeFile(parent, meta() + count(1) + output.repeat(9) + count(2).trimEnd())
  await utimes(parent, to / 1000, to / 1000)
  await writeFile(
    join(sessions, `rollout-b-${fork}.jsonl.zst`),
    zstdCompressSync(meta(fork, { forked_from_id: id }, cutoff) + count(1) + count(3)),
  )
  const expected = await scan(reference, home, ['codex'])
  assert.equal(expected.rows, 2)
  const imported = await scan(native, home, ['codex'])
  assert.equal(imported.hash, expected.hash)
  assert.deepEqual(imported.exits, [0, 0])
  const broken = join(home, 'broken')
  await mkdir(broken)
  await copyFile(join(native, entry), join(broken, entry))
  const missing = await scan(broken, home, ['codex'])
  assert.equal(missing.hash, expected.hash)
  await rm(join(broken, 'usage.db'))
  await writeFile(
    join(broken, binary),
    `#!/bin/sh
printf '%s' '{"offset":10,"records":[{"end":11,"text":"{}"}]}'
`,
    { mode: 0o700 },
  )
  const fallback = await scan(broken, home, ['codex'])
  assert.equal(fallback.hash, expected.hash)
  assert.deepEqual(fallback.exits, [0, 0])
  await rm(join(broken, 'usage.db'))
  await writeFile(join(broken, binary), '#!/bin/sh\nexec /bin/sleep 10\n')
  const cancelled = await scan(broken, home, ['codex'], true)
  assert.equal(cancelled.rows, 0)
  assert.deepEqual(cancelled.offsets, [])
  const usageRecord = event('token_usage_record', { usage })
  await appendFile(
    parent,
    '\n' +
      output.repeat(9) +
      '{bad json}\n' +
      event('event_msg', { type: 'thread_settings_applied', thread_settings: { model: 'gpt-5' } }) +
      usageRecord +
      count(2, { input_tokens: 0, output_tokens: 0 }) +
      count(3).replace('\n', '\r\n'),
  )
  const appended = await scan(native, home, ['codex'])
  assert.deepEqual(appended.exits, [0])
  assert.equal(appended.hash, (await scan(reference, home, ['codex'])).hash)
  assert.equal(appended.rows, 5)
  assert.deepEqual((await scan(native, home, ['codex'])).exits, [])
  await writeFile(parent, meta() + count(1) + output.repeat(10) + count(5))
  const rewritten = await scan(native, home, ['codex'])
  assert.equal(rewritten.hash, (await scan(reference, home, ['codex'])).hash)
  assert.deepEqual(rewritten.exits, [0])
  console.log(
    'Verified fork replay, compressed logs, append, rewrite, cancellation and invalid helper output.',
  )
}

async function main() {
  assert.equal(process.platform, 'linux')
  const home = await mkdtemp(join(tmpdir(), 'tutti-usage-'))
  try {
    const dirs = ['typescript', 'native'].map((name) => join(home, name))
    const [reference, native] = dirs
    await bundle(native)
    await mkdir(reference)
    await copyFile(join(native, entry), join(reference, 'reference.cjs'))
    execFileSync('native/usage/build.sh', [native], { stdio: 'inherit' })
    const benchmark = process.argv.includes('--bench')
    await compare(home, dirs, benchmark)
    await sessionCases(home, dirs, benchmark)
    if (!benchmark) await rolloutCases(home, dirs)
  } finally {
    await rm(home, { recursive: true, force: true })
  }
}

if (isMainThread) await main()
else
  subscribe('child_process', ({ process: child }) => {
    child.once('spawn', () => parentPort.postMessage({ type: 'spawned' }))
    child.once('close', (code) => parentPort.postMessage({ type: 'helper', code }))
  })
