// Trust boundary for replacing a host executable after a partial network read.
import { createHash } from 'node:crypto'
import { mkdir, mkdtemp, readFile, readdir, rm, symlink, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { expect, it } from 'vitest'
import {
  AGY_MANIFEST_UPDATE,
  canUpdateAgyBinary,
  installManifestBinary,
} from './manifest-binary-update'

const bytes = 'verified-binary'
const url = 'https://storage.googleapis.com/antigravity-public/fixture'
const sha512 = createHash('sha512').update(bytes).digest('hex')

async function withTarget(test: (file: string) => Promise<void>) {
  const dir = await mkdtemp(path.join(tmpdir(), 'tutti-integrity-'))
  const file = path.join(dir, 'agy')
  try {
    await writeFile(file, 'previous')
    await test(file)
    expect(await readdir(dir)).toEqual(['agy'])
  } finally {
    await rm(dir, { recursive: true, force: true })
  }
}

const install = (targetPath: string, payload: (range: string | null) => Response) =>
  installManifestBinary({
    name: 'agy',
    targetPath,
    spec: AGY_MANIFEST_UPDATE,
    platform: 'linux',
    arch: 'x64',
    env: {},
    timeoutMs: 8000,
    fetch: async (input, init) =>
      String(input) === url
        ? payload(new Headers(init?.headers).get('range'))
        : Response.json({ version: '1.5.31', url, sha512 }),
  })

it.each(['partial', 'full'])('verifies the whole file after a %s retry response', async (reply) => {
  await withTarget(async (file) => {
    const ranges: (string | null)[] = []
    await install(file, (range) => {
      ranges.push(range)
      if (ranges.length === 1)
        return new Response(bytes.slice(0, 4), {
          headers: { 'Content-Length': String(bytes.length) },
        })
      if (reply === 'full') return new Response(bytes)
      return new Response(bytes.slice(4), {
        status: 206,
        headers: { 'Content-Range': 'bytes 4-14/15' },
      })
    })
    expect(ranges).toEqual([null, 'bytes=4-'])
    expect(await readFile(file, 'utf8')).toBe(bytes)
  })
})

it('rejects a mismatched range before replacing the installed binary', async () => {
  await withTarget(async (file) => {
    await expect(
      install(file, (range) =>
        range
          ? new Response(bytes.slice(4), {
              status: 206,
              headers: { 'Content-Range': 'bytes 1-11/15' },
            })
          : new Response(bytes.slice(0, 4), { headers: { 'Content-Length': '15' } }),
      ),
    ).rejects.toThrow()
    expect(await readFile(file, 'utf8')).toBe('previous')
  })
})

it('never replaces the previous binary with a complete response with the wrong hash', async () => {
  await withTarget(async (file) => {
    await expect(install(file, () => new Response('corrupt'))).rejects.toThrow()
    expect(await readFile(file, 'utf8')).toBe('previous')
  })
})

it.skipIf(process.platform !== 'linux')(
  'does not overwrite a launcher or follow a symlink during an agy update',
  async () => {
    await withTarget(async (target) => {
      const home = path.dirname(target)
      const entry = path.join(home, '.local/bin/agy')
      await mkdir(path.dirname(entry), { recursive: true })
      try {
        await symlink(target, entry)
        expect(await canUpdateAgyBinary(entry, home)).toBe(false)
        await rm(entry)
        await writeFile(entry, '#!/bin/sh\n')
        expect(await canUpdateAgyBinary(entry, home)).toBe(false)
        await writeFile(entry, Buffer.from([127, 69, 76, 70]))
        expect(await canUpdateAgyBinary(entry, home)).toBe(true)
        expect(await canUpdateAgyBinary(target, home)).toBe(false)
      } finally {
        await rm(path.join(home, '.local'), { recursive: true, force: true })
      }
    })
  },
)

it('rejects a changed manifest version before downloading any payload', async () => {
  await withTarget(async (file) => {
    let calls = 0
    await expect(
      installManifestBinary({
        name: 'agy',
        targetPath: file,
        spec: AGY_MANIFEST_UPDATE,
        platform: 'linux',
        arch: 'x64',
        env: {},
        timeoutMs: 1000,
        expectedVersion: '1.5.31',
        fetch: async () => {
          calls++
          return Response.json({ version: '1.5.30', url, sha512 })
        },
      }),
    ).rejects.toThrow()
    expect(calls).toBe(1)
    expect(await readFile(file, 'utf8')).toBe('previous')
  })
})

it('does not replace the program when it changes during a download', async () => {
  await withTarget(async (file) => {
    await expect(
      installManifestBinary({
        name: 'agy',
        targetPath: file,
        spec: AGY_MANIFEST_UPDATE,
        platform: 'linux',
        arch: 'x64',
        env: {},
        timeoutMs: 3000,
        expectedVersion: '1.5.31',
        fetch: async (input) => {
          if (String(input) !== url) return Response.json({ version: '1.5.31', url, sha512 })
          await rm(file)
          await writeFile(file, 'concurrent version')
          return new Response(bytes)
        },
      }),
    ).rejects.toThrow()
    expect(await readFile(file, 'utf8')).toBe('concurrent version')
  })
})
