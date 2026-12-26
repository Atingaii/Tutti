// Artifact frames in the web client. The session opens each frame on the host, which then serves
// the artifact's files on its direct port under the folder it answers with, sandboxed on an opaque
// origin with the artifact policy; the frames load from there, and nothing passes through this page.

import {
  ARTIFACT_ENTRY,
  checkArtifactExportPaths,
  VERSION_BYTES,
  VERSION_FILES,
} from '@shared/artifact-files'
import type { ArtifactContent } from '@shared/artifacts'
import { CANVAS_FILE, parseCanvasDoc } from '@shared/canvas-doc'
import { planCanvasExport } from '@shared/canvas-overview'
import type { ArtifactOpenResult } from '@shared/ipc'
import { portErrorCode } from '@shared/port-rpc'
import type { HostLink } from '@shared/remote/link'
import { saveFolder, type FolderFile } from './exports'

const FRAME_PATH = '/frame/'

/** `artifact:open`: the frame's folder on the host's origin, which `close` gives back. */
export async function openFrame(link: HostLink, id: string): Promise<ArtifactOpenResult> {
  let path: unknown
  try {
    path = ((await link.request('artifacts.openFrame', { id })) as { path?: unknown } | null)?.path
  } catch (error) {
    if (portErrorCode(error) === 'not_found') return { failed: 'not_found' }
    throw error
  }
  if (typeof path !== 'string' || !path.startsWith(FRAME_PATH) || !path.endsWith('/')) {
    throw new Error('The host named no frame for the artifact')
  }
  return { url: `${location.origin}${path}` }
}

/** `artifact:close`: the host stops serving the frame at `url`. */
export async function closeFrame(link: HostLink, url: string): Promise<void> {
  const parsed = URL.parse(url)
  if (!parsed || parsed.origin !== location.origin) return
  await link.request('artifacts.closeFrame', { path: parsed.pathname })
}

/**
 * `artifact:export` for a version of several files: each into the folder the user picks, in the
 * folders its path names. False when the user cancelled.
 */
export async function exportFiles(
  link: HostLink,
  id: string,
  read: ArtifactContent,
): Promise<boolean> {
  return saveFolder(async () => {
    const paths = read.files.map((file) => file.path)
    if (paths.length > VERSION_FILES) throw new Error('Too many artifact files')
    checkArtifactExportPaths(paths)
    const files: FolderFile[] = []
    let remaining = VERSION_BYTES
    for (const path of paths) {
      const { bytes } = (await link.request('artifacts.file', {
        id,
        version: read.version,
        path,
      })) as { bytes: ArrayBuffer }
      remaining -= bytes.byteLength
      if (remaining < 0) throw new Error('Artifact files are too large')
      files.push({ path, bytes })
    }
    const canvas = files.find((file) => file.path === CANVAS_FILE)
    if (canvas && typeof canvas.bytes !== 'string') {
      const { i18n } = await import('@renderer/lib/i18n')
      const plan = planCanvasExport(
        parseCanvasDoc(new TextDecoder().decode(canvas.bytes)),
        paths,
        read.title,
        {
          zoomIn: i18n.t('artifacts:overview.zoomIn'),
          zoomOut: i18n.t('artifacts:overview.zoomOut'),
          fit: i18n.t('artifacts:overview.fit'),
          empty: i18n.t('artifacts:overview.empty'),
          lang: i18n.language,
        },
      )
      if (plan) {
        if (plan.remappedIndexPath) {
          files.find((file) => file.path === ARTIFACT_ENTRY)!.path = plan.remappedIndexPath
        }
        if (plan.canvasJson !== null) canvas.bytes = plan.canvasJson
        files.push({ path: ARTIFACT_ENTRY, bytes: plan.overview })
      }
    }
    return files
  })
}
