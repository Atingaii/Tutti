// Merge only the four expected CI outputs before signing the two desktop update feeds.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { createReadStream } from 'node:fs'
import { copyFile, mkdir, readFile, stat, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { parse, stringify } from 'yaml'

const [version, artifacts, output, notes] = process.argv.slice(2)
assert(
  /^\d+\.\d+\.\d+$/.test(version) && artifacts && output && notes,
  'Expected version, extracted CI artifacts, release directory and release notes',
)
const releaseNotes = (await readFile(notes, 'utf8')).trim()
assert(releaseNotes)
const releaseDate = new Date().toISOString()
await mkdir(output, { recursive: true })
for (const platform of ['mac', 'win']) {
  const mac = platform === 'mac'
  const manifest = mac ? 'latest-mac.yml' : 'latest.yml'
  const files = []
  for (const arch of ['x64', 'arm64']) {
    const folder = join(artifacts, `Tutti-${platform}-${arch}`)
    const name = `Tutti-${version}-${arch}${mac ? '.dmg' : '-setup.exe'}`
    const source = join(folder, name)
    const info = parse(await readFile(join(folder, manifest), 'utf8'))
    assert.equal(info.version, version)
    assert.equal(info.path, name)
    assert.equal(info.files.length, 1)
    const size = (await stat(source)).size
    assert(size > 0)
    const hash = createHash('sha512')
    for await (const chunk of createReadStream(source)) hash.update(chunk)
    const item = { url: name, size, sha512: hash.digest('base64') }
    assert.deepEqual(info.files[0], item)
    assert.equal(info.sha512, item.sha512)
    files.push(item)
    await copyFile(source, join(output, name))
    if (!mac) {
      await copyFile(source + '.blockmap', join(output, name + '.blockmap')).catch((error) => {
        if (error.code !== 'ENOENT') throw error
      })
    }
  }
  const { url: path, sha512 } = files[0]
  const body = stringify(
    { version, files, path, sha512, releaseDate, releaseNotes },
    { lineWidth: 0 },
  )
  await writeFile(join(output, manifest), body)
}
