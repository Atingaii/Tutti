import { Buffer } from 'node:buffer'
import console from 'node:console'
import { createHash } from 'node:crypto'
import { cp, mkdir, readFile, writeFile } from 'node:fs/promises'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import assert from 'node:assert/strict'

const dir = dirname(fileURLToPath(import.meta.url))
const output = resolve(dir, '../out/browser-extension')
const manifest = JSON.parse(await readFile(join(dir, 'manifest.json'), 'utf8'))
const id = createHash('sha256')
  .update(Buffer.from(manifest.key, 'base64'))
  .digest('hex')
  .slice(0, 32)
  .replace(/./g, (digit) => 'abcdefghijklmnop'[Number.parseInt(digit, 16)])
const shared = await readFile(join(dir, '../src/shared/browser-host.ts'), 'utf8')
assert(shared.includes("DEV_BROWSER_EXTENSION_ID = '" + id + "'"))
const worker = await readFile(join(dir, 'worker.js'), 'utf8')
const host = shared.match(/NATIVE_MESSAGING_HOST_NAME = '([^']+)'/)[1]
assert(worker.includes("connectNative('" + host + "')"))
await mkdir(output, { recursive: true })
for (const file of ['worker.js', 'popup.html', 'popup.css', 'popup.js']) {
  await cp(join(dir, file), join(output, file))
}
for (const [size, name] of Object.entries(manifest.icons)) {
  await cp(join(dir, '../build/icons/' + size + 'x' + size + '.png'), join(output, name))
}
await writeFile(join(output, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n')
console.log('Tutti Browser Connector', manifest.version, id)
