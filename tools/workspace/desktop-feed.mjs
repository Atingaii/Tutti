// Stage a static GitHub-compatible mirror. Publish the version directory before replacing latest.
import assert from 'node:assert/strict'
import { createHash, createPublicKey, verify } from 'node:crypto'
import { createReadStream } from 'node:fs'
import { copyFile, mkdir, readFile, stat } from 'node:fs/promises'
import { join } from 'node:path'
import { parse } from 'yaml'
import keys from '../../src/main/update-keys.json' with { type: 'json' }

const [version, source, dest] = process.argv.slice(2)
assert(
  /^\d+\.\d+\.\d+$/.test(version) && source && dest,
  'Expected version, release folder and new destination',
)
const publicKeys = Object.values(keys.desktop).map((encoded) =>
  createPublicKey({
    format: 'jwk',
    key: { kty: 'OKP', crv: 'Ed25519', x: Buffer.from(encoded, 'base64').toString('base64url') },
  }),
)
const manifests = ['latest.yml', 'latest-mac.yml']
const files = []
for (const name of manifests) {
  const bytes = await readFile(join(source, name))
  const sig = Buffer.from(await readFile(join(source, name + '.sig'), 'utf8'), 'base64')
  const message = Buffer.concat([Buffer.from(name + '\n'), bytes])
  assert(
    publicKeys.some((key) => verify(null, message, key, sig)),
    'Invalid signature on ' + name,
  )
  const info = parse(bytes.toString())
  assert.equal(info.version, version)
  assert.equal(info.files.length, 2)
  const mac = name === 'latest-mac.yml'
  for (const arch of ['arm64', 'x64']) {
    const filename = 'Tutti-' + version + '-' + arch + (mac ? '.dmg' : '-setup.exe')
    const item = info.files.find((file) => file.url === filename)
    const path = join(source, filename)
    assert.equal((await stat(path)).size, item.size)
    const hash = createHash('sha512')
    for await (const chunk of createReadStream(path)) hash.update(chunk)
    assert.equal(hash.digest('base64'), item.sha512)
    files.push(filename)
    if (
      !mac &&
      (
        await stat(path + '.blockmap').catch((error) => {
          if (error.code !== 'ENOENT') throw error
          return null
        })
      )?.isFile()
    )
      files.push(filename + '.blockmap')
  }
  files.push(name, name + '.sig')
}
await mkdir(dest)
const archive = join(dest, 'download', 'v' + version)
const latest = join(dest, 'latest', 'download')
await mkdir(archive, { recursive: true })
await mkdir(latest, { recursive: true })
for (const name of files) await copyFile(join(source, name), join(archive, name))
for (const name of manifests) {
  await copyFile(join(archive, name), join(latest, name))
  await copyFile(join(archive, name + '.sig'), join(latest, name + '.sig'))
}
console.log('Verified and staged Tutti ' + version + ' for macOS and Windows, x64 and arm64.')
