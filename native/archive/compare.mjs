import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import console from 'node:console'
import { mkdtempSync, readFileSync, rmSync, symlinkSync } from 'node:fs'
import { createRequire } from 'node:module'
import { availableParallelism, loadavg, tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import process from 'node:process'
import { build } from 'vite'
import { pageRuntime } from '../../tools/build/page-runtime.ts'
import { run } from './run.mjs'

const base = '6b48fba83'
const digestOnly = process.argv.includes('--digest')
const variants = digestOnly ? ['node', 'largeBlock', 'goHash'] : ['original', 'node', 'go']

const folder = mkdtempSync(join(tmpdir(), 'archive-bench-'))
const reader = join(folder, 'reader')
const require = createRequire(import.meta.url)

// Replace only the payload loops in a private bundle. The host still opens all handles.
function substitute(source, start, end, replacement) {
  const from = source.indexOf(start)
  const to = source.indexOf(end, from + start.length)
  assert(from >= 0 && to > from, `Missing source block ${start}`)
  return source.slice(0, from) + replacement + source.slice(to)
}

function experiment(file, variant) {
  if (variant === 'node' || (digestOnly && file === 'zip-stream.ts')) return null
  let code = digestOnly
    ? readFileSync(resolve('src/remote-host', file), 'utf8')
    : execFileSync('git', ['show', `${base}:src/remote-host/${file}`], { encoding: 'utf8' })
  if (variant === 'original') return code
  if (variant === 'largeBlock') {
    const original = 'const HASH_CHUNK_BYTES = 64 * 1024'
    assert(code.includes(original))
    return code.replace(original, 'const HASH_CHUNK_BYTES = 1024 * 1024')
  }
  code = "import {goRead, goDigest} from 'archive-reader'\n" + code
  if (file === 'zip-stream.ts') {
    return substitute(
      code,
      'const buffer = Buffer.allocUnsafe(CHUNK_BYTES)',
      '} finally {',
      `
      const payload = goRead(handle, 'zip', signal)
      try {
        for (;;) {
          const next = await payload.next()
          if (next.done) { crc = next.value; break }
          const chunk = next.value
          if (!zip64 && size + chunk.length >= sizeLimit) {
            throw new ZipArchiveError(t('remote.archiveFileGrew'), {code:'FILE_GREW', archivePath:entry.archivePath})
          }
          size += chunk.length
          offset += chunk.length
          yield chunk
        }
      } finally { await payload.return() }
    `,
    )
  }
  code = substitute(
    code,
    '// Compute SHA-256 first',
    'const filename = params.filename',
    `
    const hashHandle = await open(params.localPath, 'r')
    let sha256
    try { sha256 = await goDigest(hashHandle, signal) } finally { await hashHandle.close() }
  `,
  )
  if (digestOnly) return code
  code = substitute(
    code,
    'const buf = Buffer.allocUnsafe(CHUNK_BYTES)',
    'if (!cancelled && !stream.closed)',
    `
    let remaining = length
    for await (const chunk of goRead(handle, 'raw', undefined, offset, length)) {
      if (cancelled || stream.closed) break
      await stream.write(chunk)
      remaining -= chunk.length
    }
  `,
  )
  return substitute(
    code,
    'const chunkBuf = Buffer.allocUnsafe(CHUNK_BYTES)',
    '} finally {',
    `
    for await (const slice of goRead(readHandle, 'raw', signal)) {
      await stream.write(slice, signal ? { signal } : undefined)
      bytesSent += slice.length
      options?.onProgress?.({ bytesSent, totalBytes: info.size })
    }
  `,
  )
}

async function compile(variant) {
  await build({
    configFile: false,
    logLevel: 'error',
    resolve: {
      alias: {
        '@shared': resolve('src/shared'),
        'archive-reader': resolve('native/archive/reader.mjs'),
      },
    },
    plugins: [
      pageRuntime(resolve('src/shared/artifact-runtime/runtime.ts')),
      {
        name: 'archive-experiment',
        enforce: 'pre',
        load(id) {
          for (const file of ['zip-stream.ts', 'file-transfer.ts']) {
            if (id === resolve('src/remote-host', file)) return experiment(file, variant)
          }
        },
      },
    ],
    build: {
      ssr: resolve('native/archive/protocol.mjs'),
      outDir: folder,
      emptyOutDir: false,
      minify: false,
      rolldownOptions: {
        output: { format: 'cjs', entryFileNames: variant + '.cjs', codeSplitting: false },
      },
    },
  })
  return require(join(folder, variant + '.cjs'))
}

try {
  console.log({
    base,
    variants,
    node: process.version,
    platform: process.platform,
    arch: process.arch,
    cpus: availableParallelism(),
    load: loadavg(),
    go: execFileSync('go', ['version'], { encoding: 'utf8' }).trim(),
  })
  execFileSync(
    'go',
    [
      'build',
      '-trimpath',
      '-buildvcs=false',
      '-ldflags=-s -w',
      '-o',
      reader,
      'native/archive/reader.go',
    ],
    { env: { ...process.env, CGO_ENABLED: '0', GOWORK: 'off' } },
  )
  process.env.ARCHIVE_READER = reader
  symlinkSync(resolve('node_modules'), join(folder, 'node_modules'))
  const modules = {}
  for (const variant of variants) modules[variant] = await compile(variant)
  await run(modules, folder, process.argv.includes('--profile'))
} finally {
  rmSync(folder, { recursive: true, force: true })
}
