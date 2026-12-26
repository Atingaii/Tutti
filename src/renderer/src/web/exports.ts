// Exports of typed artifacts in the web client: the host converts the version, and the browser
// saves what it made, one file as a download or Markdown with its pictures into a folder.

import { checkArtifactExportPaths, VERSION_BYTES } from '@shared/artifact-files'
import { EXPORT_EXTENSIONS, EXPORT_TYPES, type ArtifactExportFormat } from '@shared/artifact-types'
import { safeName } from '@shared/file-name'
import type { HostLink } from '@shared/remote/link'
import { downloadFile } from './media'

/** The directory picker of the browsers that have one. */
type DirectoryPicker = (options?: { mode?: 'readwrite' }) => Promise<FileSystemDirectoryHandle>

/** Whether this browser can save a folder, which Markdown with pictures needs. */
export function canSaveFolder(): boolean {
  return (
    typeof (window as { showDirectoryPicker?: DirectoryPicker }).showDirectoryPicker === 'function'
  )
}

export interface FolderFile {
  path: string
  bytes: ArrayBuffer | string
}

async function existing<T>(get: () => Promise<T>): Promise<T | null> {
  try {
    return await get()
  } catch (error) {
    if (error instanceof DOMException && error.name === 'NotFoundError') return null
    throw error
  }
}

async function writeFile(file: FileSystemFileHandle, bytes: ArrayBuffer | string): Promise<void> {
  const writable = await file.createWritable()
  try {
    await writable.write(bytes)
    await writable.close()
  } catch (error) {
    await writable.abort().catch(() => {})
    throw error
  }
}

/** Ask while the user's click is active, then fetch the entire version before changing the folder. */
export async function saveFolder(read: () => Promise<FolderFile[]>): Promise<boolean> {
  const picker = (window as { showDirectoryPicker?: DirectoryPicker }).showDirectoryPicker
  if (!picker) throw new Error('This browser cannot save a folder')
  let root: FileSystemDirectoryHandle
  try {
    root = await picker({ mode: 'readwrite' })
  } catch (error) {
    if (error instanceof DOMException && error.name === 'AbortError') return false
    throw error
  }
  const files = await read()
  checkArtifactExportPaths(files.map((file) => file.path))
  // The browser commits one file per close. Keep the original bytes until every close succeeds.
  const undo: (() => Promise<void>)[] = []
  let remaining = VERSION_BYTES
  try {
    for (const file of files) {
      const segments = file.path.split('/')
      let folder = root
      for (const name of segments.slice(0, -1)) {
        const parent = folder
        const found = await existing(() => parent.getDirectoryHandle(name))
        folder = found ?? (await parent.getDirectoryHandle(name, { create: true }))
        if (!found) undo.push(() => parent.removeEntry(name))
      }
      const name = segments.at(-1)!
      const found = await existing(() => folder.getFileHandle(name))
      const target = found ?? (await folder.getFileHandle(name, { create: true }))
      if (found) {
        const before = await found.getFile()
        if (before.size > remaining) throw new Error('Choose an empty export folder')
        const bytes = await before.arrayBuffer()
        remaining -= bytes.byteLength
        await writeFile(target, file.bytes)
        undo.push(() => writeFile(target, bytes))
      } else {
        undo.push(() => folder.removeEntry(name))
        await writeFile(target, file.bytes)
      }
    }
  } catch (error) {
    for (const restore of undo.reverse()) await restore().catch(() => {})
    throw error
  }
  return true
}

/** `artifact:export-as`: the host's conversion, saved by the browser. */
export async function exportAs(
  link: HostLink,
  id: string,
  version: number,
  format: ArtifactExportFormat,
  sheet: number | undefined,
  printPdf: () => Promise<string>,
): Promise<boolean> {
  if (format === 'pdf') {
    const bytes = Uint8Array.from(atob(await printPdf()), (c) => c.charCodeAt(0))
    const { title } = (await link.request('artifacts.read', { id, version })) as { title: string }
    downloadFile(new Blob([bytes], { type: EXPORT_TYPES.pdf }), `${safeName(title, id)}.pdf`)
    return true
  }
  const { title, files } = (await link.request('artifacts.export', {
    id,
    version,
    format,
    ...(sheet !== undefined && { sheet }),
  })) as {
    title: string
    files: { path: string; bytes: ArrayBuffer }[]
  }
  if (files.length > 1) return saveFolder(async () => files)
  const name = `${safeName(title, id)}.${EXPORT_EXTENSIONS[format]}`
  downloadFile(new Blob([files[0]!.bytes], { type: EXPORT_TYPES[format] }), name)
  return true
}
