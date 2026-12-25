import assert from 'node:assert/strict'
import { Buffer } from 'node:buffer'
import console from 'node:console'
import { createHash, randomBytes } from 'node:crypto'
import { chmod, mkdir, readFile, readdir, symlink, writeFile } from 'node:fs/promises'
import { Session } from 'node:inspector/promises'
import { loadavg } from 'node:os'
import { join } from 'node:path'
import { performance } from 'node:perf_hooks'
import process from 'node:process'
import { buffer } from 'node:stream/consumers'
import { clearTimeout, setTimeout } from 'node:timers'
import { setTimeout as delay } from 'node:timers/promises'
import JSZip from 'jszip'

const digest = (bytes) => createHash('sha256').update(bytes).digest('hex')
const name = 'sample/ 🦊.bin'
const size = 16 * 1024 * 1024 + 79

async function differential(env, projectPath, payload, expected) {
  const { entries, web, open, id, stream, dir, destPath } = env
  assert.deepEqual(
    entries.map((entry) => entry.archivePath),
    [name, 'sample/empty/'],
  )
  const zip64 = await buffer(stream(entries, undefined, { sizeLimit: 1024 }))
  expected.zip64 ??= digest(zip64)
  assert.equal(digest(zip64), expected.zip64)
  assert.equal(zip64.readUInt16LE(4), 45)
  assert.equal(zip64.readUInt16LE(6), 0x0808)
  assert.equal(zip64.readUInt16LE(8), 0)
  await assert.rejects(
    buffer(stream([{ ...entries[0], size: 0 }], undefined, { sizeLimit: 1024 })),
    { code: 'FILE_GREW' },
  )
  await assert.rejects(buffer(stream([{ ...entries[0], fsPath: join(dir, 'missing') }])), {
    code: 'ENOENT',
  })
  const cancel = new globalThis.AbortController()
  const iterator = stream(entries, cancel.signal)
  await iterator.next()
  const { value } = await iterator.next()
  assert(value.length > 0 && value.length < size)
  cancel.abort()
  await assert.rejects(iterator.next())
  const denied = ['../outside', 'escape']
  for (const path of denied) {
    await assert.rejects(web.request('file.archive', { paths: [path], projectPath }), {
      code: 'invalid_params',
    })
    await assert.rejects(
      open(
        id,
        { kind: 'core', service: 'file-transfer' },
        { op: 'pull-archive', paths: [path], projectPath },
      ),
      { code: 'invalid_params' },
    )
  }
  await assert.rejects(web.request('file.archive', { paths: Array(201).fill(name), projectPath }), {
    code: 'invalid_params',
  })
  await assert.rejects(
    web.request('file.read', { path: name, offset: payload.length + 1, projectPath }),
    { code: 'invalid_params' },
  )
  const range = { offset: 5, length: 100009, path: 'inside', projectPath }
  const slice = payload.subarray(range.offset, range.offset + range.length)
  const response = await web.request('file.read', range)
  assert(Buffer.from(response.bytes).equals(slice))
  const read = await open(
    id,
    { kind: 'core', service: 'file-transfer' },
    { op: 'pull-file', ...range },
  )
  const received = await new Promise((resolve, reject) => {
    const parts = []
    read.onData((chunk) => {
      parts.push(chunk)
      read.consume(chunk.length)
    })
    read.onEnd(() => resolve(Buffer.concat(parts)))
    read.onClose((err) => {
      if (err) reject(err)
    })
  })
  await read.end()
  const split = received.indexOf(10)
  assert.equal(JSON.parse(received.subarray(0, split)).length, range.length)
  assert(received.subarray(split + 1).equals(slice))
  const stalled = await open(
    id,
    { kind: 'core', service: 'file-transfer' },
    { op: 'pull-archive', paths: ['sample'], projectPath },
  )
  let bytes = 0
  await new Promise((resolve, reject) => {
    stalled.onData((chunk) => {
      bytes += chunk.length
      if (bytes >= stalled.receiveWindow) resolve()
    })
    stalled.onClose((err) => reject(err ?? new Error('Unexpected EOF')))
  })
  await delay(15)
  assert.equal(bytes, stalled.receiveWindow)
  assert.equal(stalled.remoteEnded, false)
  await stalled.cancel()
  await stalled.done
  const aborted = new globalThis.AbortController()
  await writeFile(destPath, 'existing')
  await assert.rejects(env.cancelDownload(aborted))
  assert(aborted.signal.aborted)
  assert.equal(await readFile(destPath, 'utf8'), 'existing')
  const upload = await open(
    id,
    { kind: 'core', service: 'file-transfer' },
    {
      op: 'push-file',
      filename: 'corrupt',
      sizeBytes: 3,
      sha256: '0'.repeat(64),
      targetDir: dir,
    },
  )
  const control = []
  upload.onData((chunk) => {
    control.push(chunk)
    upload.consume(chunk.length)
  })
  await upload.write(Buffer.from('bad'))
  await upload.end()
  await upload.done
  const frames = Buffer.concat(control)
    .toString()
    .trim()
    .split('\n')
    .map((line) => JSON.parse(line))
  assert.equal(frames.at(-1).error, 'checksum_mismatch')
  const files = await readdir(dir)
  assert(!files.includes('corrupt'))
  assert(!files.some((file) => file.endsWith('.part')))
  const privatePath = join(dir, 'locked')
  await mkdir(privatePath)
  await chmod(privatePath, 0)
  try {
    await assert.rejects(web.request('file.archive', { paths: [privatePath] }), {
      code: 'forbidden',
    })
  } finally {
    await chmod(privatePath, 0o700)
  }
}

async function sample(env, key, expected, variant, session) {
  const starts = env.starts()
  const startFrames = env.frames()
  const cpu = process.cpuUsage()
  const t = performance.now()
  const result = await env.cases[key]()
  const ms = performance.now() - t
  const { user, system } = process.cpuUsage(cpu)
  const frames = env.frames() - startFrames
  const profile = session ? (await session.post('Profiler.stop')).profile : undefined
  const children = env.starts() - starts
  assert.equal(
    children,
    variant === 'go' ? (key === 'desktopPush' ? 2 : 1) : Number(variant === 'goHash'),
  )
  const bytes =
    key === 'zip'
      ? result
      : key === 'webZip'
        ? Buffer.from(result.bytes)
        : await readFile(env.destPath)
  const zip = key.toLowerCase().includes('zip')
  const checksum = digest(bytes)
  if (zip && !expected.zip) {
    const parsed = await JSZip.loadAsync(bytes, { checkCRC32: true })
    assert.equal(digest(await parsed.file(name).async('nodebuffer')), expected.file)
    assert(parsed.files['sample/empty/'].dir)
    expected.zip = checksum
  }
  if (key !== 'zip') {
    assert(frames > 0)
    if (zip) assert.equal(result.entryCount, 2)
    else assert.equal(result.sha256, expected.file)
  }
  assert.equal(checksum, zip ? expected.zip : expected.file)
  return {
    ms: +ms.toFixed(2),
    nodeCpuMs: (user + system) / 1000,
    frames,
    bytes: bytes.length,
    children,
    beforeOpenMs: result.beforeOpenMs,
    profile,
  }
}

async function profile(env, key, variant, expected) {
  const session = new Session()
  session.connect()
  try {
    await session.post('Profiler.enable')
    await session.post('Profiler.setSamplingInterval', { interval: 200 })
    await session.post('Profiler.start')
    const { profile } = await sample(env, key, expected, variant, session)
    const top = profile.nodes
      .filter((n) => n.hitCount)
      .sort((a, b) => b.hitCount - a.hitCount)
      .slice(0, 8)
      .map((n) => [n.callFrame.functionName, n.hitCount])
    console.log(JSON.stringify({ profile: key, variant, samples: profile.samples.length, top }))
  } finally {
    session.disconnect()
  }
}

export async function run(modules, folder, profiling) {
  const variants = Object.keys(modules)
  const projectPath = join(folder, 'project')
  await mkdir(join(projectPath, 'sample/empty'), { recursive: true })
  const payload = randomBytes(size)
  await writeFile(join(projectPath, name), payload)
  await writeFile(join(folder, 'outside'), 'excluded')
  await symlink('../outside', join(projectPath, 'escape'))
  await symlink(name, join(projectPath, 'inside'))
  await symlink('../../outside', join(projectPath, 'sample/skip'))
  const expected = { file: digest(payload) }
  const envs = {}
  const timer = setTimeout(() => {
    throw new Error('Transfer timed out')
  }, 90000)
  try {
    for (const variant of variants) {
      const env = await modules[variant].connect(join(folder, variant), projectPath, name)
      envs[variant] = env
      await differential(env, projectPath, payload, expected)
      console.log(JSON.stringify({ differential: variant, errors: 0 }))
    }
    const cases = envs.goHash ? ['desktopPush'] : Object.keys(envs.original.cases)
    for (const key of cases) {
      for (const variant of variants) await sample(envs[variant], key, expected, variant)
      if (profiling) {
        for (const variant of variants) await profile(envs[variant], key, variant, expected)
        continue
      }
      const samples = new Map(variants.map((variant) => [variant, []]))
      for (let round = 0; round < 6; round++) {
        for (let i = 0; i < variants.length; i++) {
          const variant = variants[(i + round) % variants.length]
          const load = loadavg()[0]
          const result = await sample(envs[variant], key, expected, variant)
          console.log(JSON.stringify({ key, variant, round, load, ...result }))
          samples.get(variant).push(result.ms)
        }
      }
      for (const [variant, times] of samples) {
        times.sort((a, b) => a - b)
        const middle = times.length / 2
        const median = +((times[middle - 1] + times[middle]) / 2).toFixed(2)
        console.log(
          JSON.stringify({ summary: key, variant, median, min: times[0], max: times.at(-1) }),
        )
      }
    }
    console.log(JSON.stringify({ errors: 0, expected }))
  } finally {
    clearTimeout(timer)
    for (const env of Object.values(envs)) await env.close()
  }
}
