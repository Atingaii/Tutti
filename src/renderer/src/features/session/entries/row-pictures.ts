// The pictures a tool carries or names, keyed the same way as in the viewer.

import { drawingCall, MAX_DRAWN, type ToolDrawing } from '@shared/drawing'
import { mediaKindOfName } from '@shared/media'
import type { ThreadEntry, ToolEntry } from '@shared/thread'
import type { CarriedImageRef } from '../media/carried-image'
import { toolMedia } from '../media/named'
import { fileKey, refKey } from '../media/viewer-items'

/** A picture by the key the viewer knows it by, the same as in the call's details. */
export type RowPicture =
  | { kind: 'ref'; key: string; entryId: string; index: number; image: CarriedImageRef }
  | { kind: 'file'; key: string; entryId: string; path: string }

const pictureCache = new WeakMap<ToolEntry, { root: string | null; pictures: RowPicture[] }>()

/** A call's pictures in the order its details show them: those it carries, else the files it names. */
export function entryPictures(entry: ToolEntry, workspaceRoot?: string | null): RowPicture[] {
  const root = workspaceRoot ?? null
  const cached = pictureCache.get(entry)
  if (cached && cached.root === root) return cached.pictures
  const carried = entry.content.flatMap((content, index): RowPicture[] =>
    content.type === 'ref' && content.ref.kind === 'image'
      ? [
          {
            kind: 'ref',
            key: refKey(entry.id, index),
            entryId: entry.id,
            index,
            image: content.ref,
          },
        ]
      : [],
  )
  const named = toolMedia(entry, workspaceRoot)
    .filter((path) => mediaKindOfName(path) === 'image')
    .map((path): RowPicture => ({
      kind: 'file',
      key: fileKey(entry.id, path, workspaceRoot),
      entryId: entry.id,
      path,
    }))
  const pictures = [...carried, ...named]
  pictureCache.set(entry, { root, pictures })
  return pictures
}

// Older hosts only identify this tool by a localized title. Keep ordinary reads and screenshots
// on the tool row, even when they also carry image refs.
const GENERATION_TITLE =
  /(?:^|[\s:·/_.-])(?:image[_-]?generation|generate[ _-]?image|imagegen|生成图片)(?:$|[\s:·/_.-])/i

const legacy = new WeakMap<ToolEntry, ToolDrawing | null>()

export function drawingOfEntry(entry: ToolEntry): ToolDrawing | null {
  if (entry.permission || entry.drawingOf !== undefined) return null
  if (entry.drawing) return entry.drawing.state === 'left' ? null : entry.drawing
  if (entry.status !== 'completed' || (entry.toolKind !== 'other' && entry.toolKind !== 'execute'))
    return null
  const cached = legacy.get(entry)
  if (cached !== undefined) return cached
  const hasPictures = entryPictures(entry).length > 0
  const call = hasPictures ? drawingCall(entry) : null
  const matched =
    call?.certain ||
    (hasPictures && entry.toolKind === 'other' && GENERATION_TITLE.test(entry.title))
  const drawing: ToolDrawing | null = matched ? { state: 'done', ...call?.facts } : null
  legacy.set(entry, drawing)
  return drawing
}

export function isCompletedImageGenerationTool(entry: ThreadEntry | undefined): boolean {
  return entry?.kind === 'tool' && drawingOfEntry(entry)?.state === 'done'
}

export function drawingStatus(entry: ToolEntry): ToolEntry['status'] {
  const state = drawingOfEntry(entry)?.state
  return state === 'drawing' ? 'in_progress' : state === 'failed' ? 'failed' : entry.status
}

export type GeneratedPicture =
  | RowPicture
  | {
      kind: 'placeholder'
      key: string
      entryId: string
      drawing: ToolDrawing
    }

/** A completed gallery includes every result, even if more arrived than the tool announced. */
export function generatedImages(
  entry: ToolEntry,
  workspaceRoot?: string | null,
): GeneratedPicture[] {
  const drawing = drawingOfEntry(entry)
  if (!drawing) return []
  if (drawing.state === 'failed')
    return [{ kind: 'placeholder', key: entry.id, entryId: entry.id, drawing }]
  const made = entryPictures(entry, workspaceRoot)
  if (drawing.state === 'done') return made
  const count = Math.min(MAX_DRAWN, drawing.count ?? 1)
  const tiles: GeneratedPicture[] = [...made]
  for (let index = made.length; index < count; index++) {
    tiles.push({
      kind: 'placeholder',
      key: `${entry.id}:waiting:${index}`,
      entryId: entry.id,
      drawing,
    })
  }
  return tiles
}

/** Split in thread order without applying the ordinary thumbnail limit to generated results. */
export function splitStepPictures(
  entries: readonly ThreadEntry[],
  workspaceRoot?: string | null,
): { pictures: RowPicture[]; generatedPictures: GeneratedPicture[] } {
  const pictures: RowPicture[] = []
  const generatedPictures: GeneratedPicture[] = []
  for (const entry of entries) {
    if (entry.kind !== 'tool' || entry.drawingOf !== undefined) continue
    if (drawingOfEntry(entry)) generatedPictures.push(...generatedImages(entry, workspaceRoot))
    else pictures.push(...entryPictures(entry, workspaceRoot))
  }
  return { pictures, generatedPictures }
}

/** A generated image already has a frame in the thread. Leave other outputs in the disclosure. */
export function detailMedia(entry: ToolEntry, projectPath: string): string[] {
  const paths = toolMedia(entry, projectPath)
  return isCompletedImageGenerationTool(entry)
    ? paths.filter((path) => mediaKindOfName(path) !== 'image')
    : paths
}
