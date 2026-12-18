// The pictures a tool carries or names, keyed the same way as in the viewer.

import { mediaKindOfName } from '@shared/media'
import { diffPathOf, type ThreadEntry, type ToolEntry } from '@shared/thread'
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

export function isCompletedImageGenerationTool(
  entry: ThreadEntry | undefined,
): entry is ToolEntry & { toolKind: 'other'; status: 'completed' } {
  return (
    entry?.kind === 'tool' &&
    entry.toolKind === 'other' &&
    entry.status === 'completed' &&
    GENERATION_TITLE.test(entry.title) &&
    (entry.content.some((item) =>
      item.type === 'ref'
        ? item.ref.kind === 'image'
        : mediaKindOfName(diffPathOf(item) ?? '') === 'image',
    ) ||
      entry.locations.some(({ path }) => mediaKindOfName(path) === 'image'))
  )
}

/** Split in thread order without applying the ordinary thumbnail limit to generated results. */
export function splitStepPictures(
  entries: readonly ThreadEntry[],
  workspaceRoot?: string | null,
): { pictures: RowPicture[]; generatedPictures: RowPicture[] } {
  const pictures: RowPicture[] = []
  const generatedPictures: RowPicture[] = []
  for (const entry of entries) {
    if (entry.kind !== 'tool') continue
    const target = isCompletedImageGenerationTool(entry) ? generatedPictures : pictures
    for (const picture of entryPictures(entry, workspaceRoot)) target.push(picture)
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
