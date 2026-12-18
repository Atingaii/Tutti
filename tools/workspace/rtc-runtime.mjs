// The signed daemon overlay has to run on both Linux architectures, regardless of
// the build machine. pnpm otherwise installs only its own native binding.
import { createHash } from 'node:crypto'
import { execFile } from 'node:child_process'
import { cp, mkdir, readFile, realpath, rm, writeFile } from 'node:fs/promises'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { promisify } from 'node:util'
import { parse } from 'yaml'

const files = resolve('out/daemon/workspace-runtime')
const rtc = await realpath('node_modules/node-datachannel')
const version = JSON.parse(await readFile(join(rtc, 'package.json'), 'utf8')).version
const libc = dirname(createRequire(join(rtc, 'package.json')).resolve('detect-libc/package.json'))
const lock = parse(await readFile('pnpm-lock.yaml', 'utf8'))
await mkdir(files, { recursive: true })
for (const [source, name, entries] of [
  [rtc, 'node-datachannel', ['dist/cjs', 'dist/esm', 'LICENSE', 'package.json']],
  [libc, 'detect-libc', ['lib', 'LICENSE', 'package.json']],
]) {
  for (const file of entries)
    await cp(join(source, file), join(files, name, file), { recursive: true })
}
for (const arch of ['x64', 'arm64']) {
  const name = 'linux-' + arch + '-gnu'
  const id = '@node-datachannel/' + name
  const integrity = lock.packages[id + '@' + version]?.resolution?.integrity
  if (!integrity?.startsWith('sha512-')) throw new Error('No locked binary for ' + id)
  const url = 'https://registry.npmjs.org/' + id + '/-/' + name + '-' + version + '.tgz'
  const response = await fetch(url, { signal: AbortSignal.timeout(60000), redirect: 'error' })
  if (!response.ok) throw new Error('Cannot fetch ' + id)
  const bytes = Buffer.from(await response.arrayBuffer())
  if ('sha512-' + createHash('sha512').update(bytes).digest('base64') !== integrity)
    throw new Error('Integrity check failed for ' + id)
  const dest = join(files, id)
  await mkdir(dest, { recursive: true })
  const archive = join(dest, 'binding.tgz')
  try {
    await writeFile(archive, bytes)
    await promisify(execFile)('tar', [
      '-xzf',
      archive,
      '--strip-components=1',
      '-C',
      dest,
      'package/package.json',
      'package/node_datachannel.node',
    ])
  } finally {
    await rm(archive, { force: true })
  }
}
