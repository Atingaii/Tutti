// Direct release-manifest installer and in-place updater for single-binary CLIs (such as
// Antigravity's `agy`). Fetches the vendor's platform JSON manifest (`{ version, url, sha512 }`),
// streams the payload through the host's proxy-aware fetch while verifying SHA-512, extracts the
// binary when shipped as a `.tar.gz`, and atomically replaces the active target path (whether
// user-chosen or default).

import { execFile } from 'node:child_process'
import { createHash, randomBytes } from 'node:crypto'
import { existsSync } from 'node:fs'
import { chmod, lstat, mkdir, open, readdir, realpath, rename, rm, stat } from 'node:fs/promises'
import path from 'node:path'
import { Readable } from 'node:stream'
import { setTimeout as delay } from 'node:timers/promises'
import type { ReadableStream as WebReadableStream } from 'node:stream/web'
import { promisify } from 'node:util'
import type { Platform } from '@shared/platform'
import { renameWithRetry } from './adapter-install'
import { getEnv, type Env } from './find-command'
import { t } from './i18n'
import { proxyFetch, type Fetch } from './proxy-fetch'
import { readLimited } from './registry'
import { normalizeVersion } from './versions'

const MIB = 1024 * 1024
const REPORT_MS = 5_000
const IDLE_MS = 90_000
const MAX_ATTEMPTS = 5
const MAX_BINARY_BYTES = 512 * MIB
/** Release manifests are tiny JSON documents; refuse anything far larger. */
const MAX_MANIFEST_BYTES = 256 * 1024
/** Exact lowercase/uppercase hex length of a SHA-512 digest. */
const SHA512_HEX = /^[0-9a-f]{128}$/i

const AGY_MANIFEST_ORIGIN = 'https://antigravity-cli-auto-updater-974169037036.us-central1.run.app'
const AGY_ALLOWED_DOWNLOAD_HOSTS = new Set([
  'storage.googleapis.com',
  'antigravity-cli-auto-updater-974169037036.us-central1.run.app',
])

export interface ManifestBinaryRelease {
  version: string
  url: string
  sha512: string
}

export interface ManifestBinarySpec {
  /** HTTPS release manifest URLs for this platform and architecture, tried in order. */
  urls(platform: Platform, arch: string): readonly string[]
  /** Parses `{ version, url, sha512 }` from a manifest JSON body. */
  parse(body: string): ManifestBinaryRelease | null
  /** Executable filename inside `.tar.gz` archives (e.g. `antigravity`). */
  archiveEntry: string
  /** Default install target path when installing fresh rather than replacing an existing copy. */
  defaultTarget(env: Env, platform: Platform, home: string): string
}

export interface ManifestBinaryInstallOptions {
  /** Display name of the agent, used in error messages. */
  name: string
  spec: ManifestBinarySpec
  /** Absolute path to the binary file to install or replace in place. */
  targetPath: string
  /** The exact release the user agreed to update to. */
  expectedVersion?: string
  platform: Platform
  arch?: string
  env: Env
  timeoutMs: number
  signal?: AbortSignal
  /** The host's proxy-aware fetch; defaults to `proxyFetch(() => env, platform)`. */
  fetch?: Fetch
  onOutput?(text: string): void
}

export interface InstalledManifestBinary {
  version: string
  path: string
  url: string
  sha512: string
}

type Decompress = (input: string, output: string) => Promise<unknown>

let cachedMusl: boolean | null = null

function isMuslLinux(): boolean {
  if (cachedMusl !== null) return cachedMusl
  cachedMusl =
    process.platform === 'linux' &&
    (existsSync('/lib/libc.musl-x86_64.so.1') || existsSync('/lib/libc.musl-aarch64.so.1'))
  return cachedMusl
}

/**
 * Official Antigravity CLI release manifest URLs for the given platform and architecture, matching
 * the official `install.sh` and `install.ps1` installers.
 */
export function agyManifestUrls(platform: Platform, arch: string, musl?: boolean): string[] {
  const osName = platform === 'win32' ? 'windows' : platform
  const machine = arch === 'x64' ? 'amd64' : arch === 'arm64' ? 'arm64' : null
  if (!machine || (osName !== 'darwin' && osName !== 'linux' && osName !== 'windows')) {
    return []
  }
  if (osName === 'linux' && (musl ?? isMuslLinux())) {
    return [
      `${AGY_MANIFEST_ORIGIN}/manifests/linux_${machine}_musl.json`,
      `${AGY_MANIFEST_ORIGIN}/manifests/linux_${machine}.json`,
    ]
  }
  return [`${AGY_MANIFEST_ORIGIN}/manifests/${osName}_${machine}.json`]
}

/** Parses and validates an Antigravity release manifest `{ version, url, sha512 }`. */
export function parseAgyManifest(body: string): ManifestBinaryRelease | null {
  let parsed: unknown
  try {
    parsed = JSON.parse(body) as unknown
  } catch {
    return null
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) return null
  const record = parsed as Record<string, unknown>
  const version = normalizeVersion(record.version)
  if (!version) return null
  if (typeof record.url !== 'string') return null
  let parsedUrl: URL
  try {
    parsedUrl = new URL(record.url)
  } catch {
    return null
  }
  if (parsedUrl.protocol !== 'https:' || !AGY_ALLOWED_DOWNLOAD_HOSTS.has(parsedUrl.hostname)) {
    return null
  }
  if (typeof record.sha512 !== 'string' || !SHA512_HEX.test(record.sha512)) return null
  return {
    version,
    url: parsedUrl.href,
    sha512: record.sha512.toLowerCase(),
  }
}

/** Default binary path used when installing Antigravity CLI fresh. */
export function agyDefaultTarget(env: Env, platform: Platform, home: string): string {
  if (platform === 'win32') {
    const local = getEnv(env, 'LOCALAPPDATA', platform) ?? path.win32.join(home, 'AppData', 'Local')
    return path.win32.join(local, 'agy', 'bin', 'agy.exe')
  }
  const userHome = getEnv(env, 'HOME', platform) ?? home
  return path.posix.join(userHome, '.local', 'bin', 'agy')
}

export const AGY_MANIFEST_UPDATE: ManifestBinarySpec = {
  urls: (platform, arch) => agyManifestUrls(platform, arch),
  parse: parseAgyManifest,
  archiveEntry: 'antigravity',
  defaultTarget: agyDefaultTarget,
}

/** Human-readable command line describing an in-place manifest update to `targetPath`. */
export function manifestUpdateCommand(manifestUrl: string, targetPath: string): string {
  return `${manifestUrl} -> ${targetPath}`
}

function platformPath(platform: Platform): typeof path.posix {
  return platform === 'win32' ? path.win32 : path.posix
}

function downloadName(url: string): string {
  try {
    return decodeURIComponent(new URL(url).pathname.split('/').pop() ?? url) || url
  } catch {
    return url
  }
}

function formatSeconds(ms: number): string {
  return String(Math.round(ms / 100) / 10)
}

function formatSize(bytes: number): string {
  if (bytes >= MIB) return `${(bytes / MIB).toFixed(1)} MB`
  if (bytes >= 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${bytes} B`
}

function isTarGzUrl(url: string): boolean {
  try {
    const pathname = new URL(url).pathname.toLowerCase()
    return pathname.endsWith('.tar.gz') || pathname.endsWith('.tgz')
  } catch {
    return false
  }
}

async function loadDecompress(): Promise<Decompress> {
  const module = (await import('decompress')) as unknown as { default?: Decompress }
  return module.default ?? (module as unknown as Decompress)
}

function downloadFailure(
  url: string,
  timeoutMs: number,
  signal: AbortSignal | undefined,
  timeout: AbortSignal,
  error: unknown,
): Error {
  if (signal?.aborted) return new Error(t('agent.installStopped'))
  if (timeout.aborted) {
    return new Error(
      t('agent.binaryInstall.downloadTimedOut', {
        name: downloadName(url),
        seconds: formatSeconds(timeoutMs),
      }),
    )
  }
  return new Error(
    t('agent.binaryInstall.downloadError', {
      name: downloadName(url),
      reason: (error as Error).message,
    }),
  )
}

/** Fetches and parses the first valid release manifest from `urls`. */
export async function fetchManifestRelease(options: {
  name: string
  urls: readonly string[]
  parse(body: string): ManifestBinaryRelease | null
  timeoutMs: number
  signal?: AbortSignal
  fetch?: Fetch
}): Promise<ManifestBinaryRelease> {
  const urls = options.urls.filter((url) => url.startsWith('https://'))
  if (urls.length === 0) throw new Error(t('agent.update.noVersion', { package: options.name }))
  let lastError: Error | null = null
  for (const url of urls) {
    const timeout = AbortSignal.timeout(options.timeoutMs)
    const signal = options.signal ? AbortSignal.any([options.signal, timeout]) : timeout
    let response: Response
    try {
      response = await (options.fetch ?? fetch)(url, { signal, redirect: 'follow' })
    } catch {
      if (options.signal?.aborted) throw new Error(t('agent.update.stopped'))
      lastError = timeout.aborted
        ? new Error(t('agent.update.timeout', { seconds: String(options.timeoutMs / 1000) }))
        : new Error(t('agent.update.offline'))
      continue
    }
    if (!response.ok) {
      void response.body?.cancel()
      lastError = new Error(
        t('agent.binaryInstall.downloadFailed', { url, status: String(response.status) }),
      )
      continue
    }
    let body: string | null
    try {
      body = await readLimited(response, MAX_MANIFEST_BYTES)
    } catch {
      if (options.signal?.aborted) throw new Error(t('agent.update.stopped'))
      lastError = timeout.aborted
        ? new Error(t('agent.update.timeout', { seconds: String(options.timeoutMs / 1000) }))
        : new Error(t('agent.update.offline'))
      continue
    }
    const release = body === null ? null : options.parse(body)
    if (release) return release
    lastError = new Error(t('agent.update.noVersion', { package: options.name }))
  }
  throw lastError ?? new Error(t('agent.update.noVersion', { package: options.name }))
}

// A custom shell wrapper or symlink must keep its own update mechanism.
export async function canUpdateAgyBinary(file: string, home: string): Promise<boolean> {
  if (file !== path.join(home, '.local/bin/agy') && file !== path.join(home, '.gemini/bin/agy'))
    return false
  try {
    if ((await realpath(file)) !== file) return false
    const info = await stat(file)
    if (!info.isFile() || info.uid !== process.getuid?.()) return false
    const handle = await open(file, 'r')
    try {
      const magic = Buffer.alloc(4)
      await handle.read(magic, 0, 4, 0)
      return magic.readUInt32BE() === 0x7f454c46
    } finally {
      await handle.close()
    }
  } catch {
    return false
  }
}

function payloadSize(response: Response, offset: number, known: number | null): number | null {
  const invalid = () => new Error(t('agent.binaryInstall.invalidRange'))
  const length = response.headers.get('content-length')
  const size = length === null ? null : Number(length)
  if (size !== null && (!Number.isSafeInteger(size) || size < 1 || size > MAX_BINARY_BYTES))
    throw invalid()
  if (response.status === 200) return size
  const match = /^bytes (\d+)-(\d+)\/(\d+)$/i.exec(response.headers.get('content-range') ?? '')
  if (!match || !offset) throw invalid()
  const start = Number(match[1])
  const end = Number(match[2])
  const total = Number(match[3])
  if (
    start !== offset ||
    end < start ||
    end >= total ||
    total > MAX_BINARY_BYTES ||
    (known !== null && total !== known) ||
    (size !== null && size !== end - start + 1)
  )
    throw invalid()
  return total
}

// Keep the partial payload private to this update. Reuse only the bytes that
// reached disk, and verify the entire file against the original manifest.
async function downloadVerifiedPayload(
  release: ManifestBinaryRelease,
  file: string,
  net: Fetch,
  options: ManifestBinaryInstallOptions,
  signal: AbortSignal,
  timeout: AbortSignal,
): Promise<string> {
  const out = await open(file, 'wx', 0o600)
  let hash = createHash('sha512')
  let bytes = 0
  let total: number | null = null
  let lastBytes = 0
  let lastTime = Date.now()
  const report = () => {
    const now = Date.now()
    const size = formatSize(bytes) + (total ? ' / ' + formatSize(total) : '')
    const rate = formatSize(((bytes - lastBytes) * 1000) / Math.max(now - lastTime, 1))
    options.onOutput?.(t('agent.binaryInstall.transfer', { size, rate }) + '\n')
    lastTime = now
    lastBytes = bytes
  }
  try {
    for (let attempt = 1; ; attempt++) {
      if (attempt > 1) {
        options.onOutput?.(
          t('agent.binaryInstall.resume', { size: formatSize(bytes), attempt, max: MAX_ATTEMPTS }) +
            '\n',
        )
        await delay(1000 * 2 ** (attempt - 2), undefined, { signal })
      }
      const idle = new AbortController()
      const timer = setTimeout(() => idle.abort(), IDLE_MS)
      const request = AbortSignal.any([signal, idle.signal])
      let retryable = true
      try {
        const response = await net(release.url, {
          headers: {
            'accept-encoding': 'identity',
            ...(bytes ? { range: 'bytes=' + bytes + '-' } : {}),
          },
          signal: request,
          redirect: 'error',
        })
        if ((response.status !== 200 && response.status !== 206) || !response.body) {
          await response.body?.cancel().catch(() => {})
          retryable = [408, 429, 500, 502, 503, 504].includes(response.status)
          throw new Error(
            t('agent.binaryInstall.downloadFailed', {
              url: downloadName(release.url),
              status: String(response.status),
            }),
          )
        }
        retryable = false
        total = payloadSize(response, bytes, total)
        // A server ignoring Range sent the entire archive. Never append that response.
        if (response.status === 200 && bytes) {
          await out.truncate(0)
          bytes = lastBytes = 0
          lastTime = Date.now()
          hash = createHash('sha512')
        }
        const stream = Readable.fromWeb(response.body as WebReadableStream<Uint8Array>, {
          signal: request,
        })
        retryable = true
        for await (const chunk of stream) {
          retryable = false
          if (bytes + chunk.length > (total ?? MAX_BINARY_BYTES))
            throw new Error(t('agent.binaryInstall.invalidRange'))
          const { bytesWritten } = await out.write(chunk, 0, chunk.length, bytes)
          if (bytesWritten !== chunk.length) throw new Error(t('agent.binaryInstall.incomplete'))
          hash.update(chunk)
          bytes += chunk.length
          timer.refresh()
          if (Date.now() - lastTime >= REPORT_MS) report()
          retryable = true
        }
        if (!bytes || (total !== null && bytes !== total))
          throw new Error(t('agent.binaryInstall.incomplete'))
        if (lastBytes !== bytes) report()
        return hash.digest('hex')
      } catch (error) {
        // A socket can close after delivering the final advertised byte.
        if (retryable && total !== null && bytes === total && !signal.aborted)
          return hash.digest('hex')
        if (signal.aborted || attempt === MAX_ATTEMPTS || !retryable) throw error
      } finally {
        clearTimeout(timer)
        idle.abort()
      }
    }
  } catch (error) {
    throw downloadFailure(release.url, options.timeoutMs, options.signal, timeout, error)
  } finally {
    await out.close()
  }
}

/** Locates the extracted binary inside `dir`, matching `entryName` at top level or one level down. */
async function findExtractedBinary(
  dir: string,
  entryName: string,
  platform: Platform,
): Promise<string | null> {
  const p = platformPath(platform)
  const direct = p.join(dir, entryName)
  if ((await lstat(direct).catch(() => null))?.isFile()) return direct
  const entries = await readdir(dir, { withFileTypes: true }).catch(() => [])
  for (const entry of entries) {
    if (!entry.isDirectory()) continue
    const nested = p.join(dir, entry.name, entryName)
    if ((await lstat(nested).catch(() => null))?.isFile()) return nested
  }
  return null
}

/**
 * Downloads the latest release from the vendor's manifest, checks its SHA-512 digest, and replaces
 * `targetPath` atomically. On Windows, renames an existing executable aside first so an in-use
 * binary can be replaced safely and rolls back if moving the new file into place fails.
 */
export async function installManifestBinary(
  options: ManifestBinaryInstallOptions,
): Promise<InstalledManifestBinary> {
  const { platform, spec } = options
  const arch = options.arch ?? process.arch
  const urls = spec.urls(platform, arch)
  const net = options.fetch ?? proxyFetch(() => options.env, platform)
  const dest = await realpath(options.targetPath).catch(() => options.targetPath)
  const original = options.expectedVersion ? await stat(dest) : null
  if (original && platform === 'linux' && dest !== options.targetPath)
    throw new Error(t('agent.binaryInstall.offerChanged'))
  const release = await fetchManifestRelease({
    name: options.name,
    urls,
    parse: spec.parse,
    timeoutMs: Math.min(options.timeoutMs, 30_000),
    signal: options.signal,
    fetch: net,
  })
  if (options.signal?.aborted) throw new Error(t('agent.installStopped'))
  if (options.expectedVersion && options.expectedVersion !== release.version) {
    throw new Error(t('agent.binaryInstall.offerChanged'))
  }

  const p = platformPath(platform)
  const dir = p.dirname(dest)
  await mkdir(dir, { recursive: true })

  const token = randomBytes(6).toString('hex')
  const downloadFile = p.join(dir, `.kettu-update-${token}.download`)
  const extractDir = p.join(dir, `.kettu-update-${token}.extract`)
  const stagedFile = p.join(dir, `.kettu-update-${token}.staged`)
  const timeout = AbortSignal.timeout(options.timeoutMs)
  const signal = options.signal ? AbortSignal.any([options.signal, timeout]) : timeout

  try {
    options.onOutput?.(
      `${t('agent.binaryInstall.downloadStart', { name: downloadName(release.url) })}\n`,
    )
    const actualSha512 = await downloadVerifiedPayload(
      release,
      downloadFile,
      net,
      options,
      signal,
      timeout,
    )
    if (actualSha512 !== release.sha512) {
      throw new Error(
        t('agent.binaryInstall.sha512Mismatch', {
          expected: release.sha512,
          actual: actualSha512,
        }),
      )
    }

    if (options.signal?.aborted) throw new Error(t('agent.installStopped'))

    if (isTarGzUrl(release.url)) {
      options.onOutput?.(`${t('agent.binaryInstall.extracting')}\n`)
      await mkdir(extractDir, { mode: 0o700 })
      if (platform === 'linux' && spec === AGY_MANIFEST_UPDATE && original) {
        // The workspace already requires tar. Extract just the verified member
        // without buffering both the archive and the entire CLI in the host.
        await promisify(execFile)(
          'tar',
          ['-xzf', downloadFile, '-C', extractDir, '--', spec.archiveEntry],
          {
            env: { PATH: '/usr/bin:/bin' },
            signal,
          },
        )
      } else {
        const decompress = await loadDecompress()
        await decompress(downloadFile, extractDir)
      }
      const extracted = await findExtractedBinary(extractDir, spec.archiveEntry, platform)
      if (!extracted) {
        throw new Error(t('agent.binaryInstall.programMissing', { command: spec.archiveEntry }))
      }
      await rename(extracted, stagedFile)
      if (platform !== 'win32') await chmod(stagedFile, 0o755)
    } else {
      await rename(downloadFile, stagedFile)
      if (platform !== 'win32') await chmod(stagedFile, 0o755)
    }

    if (timeout.aborted) {
      throw new Error(
        t('agent.binaryInstall.downloadTimedOut', {
          name: downloadName(release.url),
          seconds: formatSeconds(options.timeoutMs),
        }),
      )
    }
    if (options.signal?.aborted) throw new Error(t('agent.installStopped'))

    const current = await stat(dest).catch(() => null)
    if (
      original &&
      (original.ino !== current?.ino ||
        original.dev !== current.dev ||
        original.size !== current.size ||
        original.mtimeMs !== current.mtimeMs ||
        (await realpath(options.targetPath)) !== dest)
    ) {
      throw new Error(t('agent.binaryInstall.offerChanged'))
    }
    const existed = current?.isFile() ?? false
    if (platform === 'win32' && existed) {
      const backup = `${dest}.old`
      await rm(backup, { force: true }).catch(() => {})
      await renameWithRetry(dest, backup, platform)
      try {
        await renameWithRetry(stagedFile, dest, platform)
      } catch (error) {
        await renameWithRetry(backup, dest, platform).catch(() => {})
        throw error
      }
      await rm(backup, { force: true }).catch(() => {})
    } else {
      await renameWithRetry(stagedFile, dest, platform)
    }

    return {
      version: release.version,
      path: dest,
      url: release.url,
      sha512: release.sha512,
    }
  } finally {
    await rm(downloadFile, { force: true }).catch(() => {})
    await rm(stagedFile, { force: true }).catch(() => {})
    await rm(extractDir, { recursive: true, force: true }).catch(() => {})
  }
}
