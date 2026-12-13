// Build one file at a time so packaging also works on small Linux hosts.
import { readdir, readFile, stat, utimes, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { promisify } from 'node:util'
import { brotliCompress, constants, gzip } from 'node:zlib'

const compressGzip = promisify(gzip)
const compressBrotli = promisify(brotliCompress)

async function writeVariant(path, bytes, source) {
  await writeFile(path, bytes)
  await utimes(path, source.atime, source.mtime)
}

const dir = join(process.argv[2], 'assets')
for (const file of await readdir(dir, { recursive: true, withFileTypes: true })) {
  if (!file.isFile() || !/\.(js|css|wasm)$/.test(file.name)) continue
  const path = join(file.parentPath, file.name)
  const source = await stat(path)
  if (source.size <= 1024) continue
  const original = await readFile(path)
  const gz = await compressGzip(original, { level: 9 })
  await writeVariant(path + '.gz', gz, source)
  const br = await compressBrotli(original, {
    params: { [constants.BROTLI_PARAM_QUALITY]: 10 },
  })
  if (br.length < gz.length) await writeVariant(path + '.br', br, source)
}
