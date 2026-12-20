// The offline connector ships with Tutti. Export is explicit and never executes downloaded code.
import { createHash } from 'node:crypto'
import { mkdir, open, readFile, rm } from 'node:fs/promises'
import { join } from 'node:path'
import type { BrowserExtensionSaveResult, ExternalExtensionInstance } from '@shared/browser'
import { DEV_BROWSER_EXTENSION_ID, NATIVE_MESSAGING_HOST_NAME } from '@shared/browser-host'
import manifestText from '../../../browser-extension/manifest.json?raw'

interface ConnectorManifest {
  key: string
  version: string
  icons: Record<string, string>
}

const manifest: ConnectorManifest = JSON.parse(manifestText)
const connectorId = createHash('sha256')
  .update(Buffer.from(manifest.key, 'base64'))
  .digest('hex')
  .slice(0, 32)
  .replace(/./g, (digit) => 'abcdefghijklmnop'[Number.parseInt(digit, 16)]!)

function versionParts(value: string): number[] | null {
  if (!/^\d{1,5}(?:\.\d{1,5}){0,3}$/.test(value)) return null
  const parts = value.split('.').map(Number)
  return parts.every((part) => part <= 65535) ? parts : null
}

function needsUpdate(current: string, bundled: number[]): boolean {
  const parts = versionParts(current)
  if (!parts) return false
  for (let i = 0; i < 4; i++) {
    const difference = (bundled[i] ?? 0) - (parts[i] ?? 0)
    if (difference !== 0) return difference > 0
  }
  return false
}

export function bundledExtensionUpdate(
  profiles: readonly Pick<
    ExternalExtensionInstance,
    'instanceId' | 'extensionId' | 'extensionVersion'
  >[],
) {
  const bundled = versionParts(manifest.version)
  if (!bundled || connectorId !== DEV_BROWSER_EXTENSION_ID) return null
  return {
    version: manifest.version,
    outdatedInstanceIds: profiles
      .filter(
        (profile) =>
          profile.extensionId === connectorId && needsUpdate(profile.extensionVersion, bundled),
      )
      .map((profile) => profile.instanceId),
  }
}

async function readBundledIcon(size: string): Promise<Buffer> {
  const resources = {
    '16': () => import('../../../build/icons/16x16.png?asset'),
    '32': () => import('../../../build/icons/32x32.png?asset'),
    '48': () => import('../../../build/icons/48x48.png?asset'),
    '128': () => import('../../../build/icons/128x128.png?asset'),
  }
  const load = resources[size as keyof typeof resources]
  if (!load) throw new Error('Unknown connector icon')
  return readFile((await load()).default)
}

async function connectorArchive(readIcon: typeof readBundledIcon): Promise<Buffer> {
  const [{ default: JSZip }, worker, popup, styles, script] = await Promise.all([
    import('jszip'),
    import('../../../browser-extension/worker.js?raw'),
    import('../../../browser-extension/popup.html?raw'),
    import('../../../browser-extension/popup.css?raw'),
    import('../../../browser-extension/popup.js?raw'),
  ])
  if (
    !bundledExtensionUpdate([]) ||
    !worker.default.includes(`connectNative('${NATIVE_MESSAGING_HOST_NAME}')`)
  ) {
    throw new Error('Invalid bundled connector')
  }
  const zip = new JSZip()
  zip.file('manifest.json', manifestText)
  zip.file('worker.js', worker.default)
  zip.file('popup.html', popup.default)
  zip.file('popup.css', styles.default)
  zip.file('popup.js', script.default)
  for (const [size, file] of Object.entries(manifest.icons)) {
    if (file !== `icon${size}.png`) throw new Error('Invalid bundled icon name')
    zip.file(file, await readIcon(size))
  }
  return zip.generateAsync({ type: 'nodebuffer', compression: 'DEFLATE' })
}

export class BrowserExtensionUpdater {
  private pending: Promise<BrowserExtensionSaveResult> | null = null

  constructor(
    private readonly downloadsDir: () => string,
    private readonly reveal: (file: string) => void,
    private readonly readIcon = readBundledIcon,
  ) {}

  save(): Promise<BrowserExtensionSaveResult> {
    return (this.pending ??= this.performDownload().finally(() => {
      this.pending = null
    }))
  }

  private async performDownload(): Promise<BrowserExtensionSaveResult> {
    let dir: string
    try {
      dir = this.downloadsDir()
      await mkdir(dir, { recursive: true })
    } catch {
      return 'storage-error'
    }
    let data: Buffer
    try {
      data = await connectorArchive(this.readIcon)
    } catch {
      return 'failed'
    }
    for (let index = 0; index < 100; index++) {
      const suffix = index ? ` (${index})` : ''
      const name = `Tutti-Browser-Connector-${manifest.version}${suffix}.zip`
      const file = join(dir, name)
      let handle
      try {
        handle = await open(file, 'wx', 0o600)
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code === 'EEXIST') continue
        return 'storage-error'
      }
      try {
        await handle.writeFile(data)
        await handle.close()
      } catch {
        await handle.close().catch(() => {})
        await rm(file, { force: true }).catch(() => {})
        return 'storage-error'
      }
      try {
        this.reveal(file)
      } catch {
        // The completed ZIP stays in Downloads even if the file manager is unavailable.
      }
      return 'saved'
    }
    return 'storage-error'
  }
}
