// A project's files as the Files pane lists, reads and searches them through the agent host.

import type { MediaFile, MediaGrant } from './media'

/** Paths are relative to the project's root, with `/` between segments on every platform. */
export interface FileList {
  paths: string[]
  /** Folders with nothing in them on disk, which no path in `paths` names. */
  folders: string[]
  /**
   * Files git ignores, outside the folders of `ignoredFolders`. Absent outside a repository, and
   * from a host that lists none.
   */
  ignored?: string[]
  /** Folders git ignores as a whole, whose insides are read with `files.listFolder` when opened. */
  ignoredFolders?: string[]
  /**
   * Symlinked folders pointing outside the project root, omitted when empty. Not expanded into to
   * preserve workspace boundaries.
   */
  externalSymlinks?: string[]
  /** The project holds more files than FILE_LIST_LIMIT; the list stops there. */
  truncated: boolean
}

/** A folder's own files and folders, by their paths from the project's root. */
export interface FolderList {
  files: string[]
  folders: string[]
  /**
   * Direct symlinked folders pointing outside the project root, omitted when empty. Not expanded
   * into to preserve workspace boundaries.
   */
  externalSymlinks?: string[]
  /** The folder holds more than FILE_LIST_LIMIT entries; the list stops there. */
  truncated: boolean
}

export type FileContent =
  // `version` is the SHA-256 of the bytes; `editable` is false when they are not valid UTF-8, or
  // the file is one an agent keeps for itself.
  | { kind: 'text'; path: string; size: number; text: string; version: string; editable: boolean }
  // Named as media or a document and its first bytes say which kind: not read, but granted on the
  // media scheme.
  | { kind: 'media'; path: string; grant: MediaGrant }
  | { kind: 'binary'; path: string; size: number }
  // Larger than `limit`, which is FILE_READ_LIMIT (or HTML_PREVIEW_LIMIT for HTML files); not read.
  | { kind: 'too-large'; path: string; size: number; limit: number }

/**
 * `files.read` as a paired device gets it: a media file is described, not granted, since only
 * main serves the media scheme; the device reads its bytes with `media.read`.
 */
export type DeviceFileContent =
  | Exclude<FileContent, { kind: 'media' }>
  | { kind: 'media'; path: string; media: Omit<MediaFile, 'path'> }

/** A saved file's new version and size in bytes. */
export interface FileWritten {
  version: string
  size: number
}

export interface FileMatch {
  path: string
  line: number // 1-based
  text: string // the line, windowed to FILE_MATCH_CHARS around the first match
}

export interface FileSearch {
  matches: FileMatch[]
  /** More lines match than FILE_SEARCH_LIMIT. */
  truncated: boolean
}

export const FILE_LIST_LIMIT = 50_000
export const FILE_READ_LIMIT = 1024 * 1024
/** Maximum size in bytes for reading and previewing HTML files (10 MB). */
export const HTML_PREVIEW_LIMIT = 10_000_000
/** Threshold in bytes above which an HTML preview displays a dismissible large-file banner (2 MB). */
export const HTML_PREVIEW_WARN_BYTES = 2_000_000
export const FILE_SEARCH_LIMIT = 500
export const FILE_MATCH_CHARS = 300

const FILE_MATCH_ELLIPSIS = '…'
// Keep a short lead before the first match so the keyword stays visible inside narrow one-line rows.
const FILE_MATCH_LEAD_CHARS = 24
const WHITESPACE_CHAR = /\s/

function isHighSurrogate(code: number): boolean {
  return code >= 0xd800 && code <= 0xdbff
}

function isLowSurrogate(code: number): boolean {
  return code >= 0xdc00 && code <= 0xdfff
}

function findFirstMatch(text: string, query: string): { start: number; end: number } | null {
  if (query === '') return null
  const lowerQuery = query.toLowerCase()
  if (lowerQuery === '') return null
  const lowerText = text.toLowerCase()
  const matchAt = lowerText.indexOf(lowerQuery)
  if (matchAt < 0) return null
  if (lowerText.length === text.length) {
    return { start: matchAt, end: Math.min(text.length, matchAt + lowerQuery.length) }
  }
  // Map offsets back to `text` when case folding changes UTF-16 length (e.g. U+0130 -> "i\u0307").
  let lowerOffset = 0
  let start = -1
  let end = text.length
  const matchEndInLower = matchAt + lowerQuery.length
  for (let i = 0; i < text.length;) {
    const code = text.codePointAt(i)!
    const step = code > 0xffff ? 2 : 1
    const foldedLen = text.slice(i, i + step).toLowerCase().length
    const nextLowerOffset = lowerOffset + foldedLen
    if (start < 0 && nextLowerOffset > matchAt) start = i
    if (start >= 0 && nextLowerOffset >= matchEndInLower) {
      end = i + step
      break
    }
    lowerOffset = nextLowerOffset
    i += step
  }
  return start >= 0 ? { start, end } : null
}

/**
 * Formats a content-search match line within `maxChars` UTF-16 code units.
 * Lines already within `maxChars` (after stripping a trailing CR) are returned unchanged.
 * Longer lines are windowed around the first case-insensitive literal match of `query`, keeping
 * UTF-16 surrogate pairs intact, skipping redundant leading whitespace after a leading cut, and
 * marking omitted ends with U+2026.
 */
export function formatFileMatchPreview(
  line: string,
  query: string,
  maxChars = FILE_MATCH_CHARS,
): string {
  const text = line.endsWith('\r') ? line.slice(0, -1) : line
  if (maxChars <= 0) return ''
  if (text.length <= maxChars) return text
  if (maxChars === 1) return FILE_MATCH_ELLIPSIS

  const match = findFirstMatch(text, query)
  if (match === null) {
    let end = maxChars - 1
    if (
      end > 0 &&
      end < text.length &&
      isLowSurrogate(text.charCodeAt(end)) &&
      isHighSurrogate(text.charCodeAt(end - 1))
    ) {
      end--
    }
    return `${text.slice(0, end)}${FILE_MATCH_ELLIPSIS}`
  }

  const matchLen = match.end - match.start
  const remainingAfterMatch = text.length - match.end
  const maxBodyWithLeadingOnly = maxChars - 1
  const maxBodyWithBoth = Math.max(0, maxChars - 2)
  const balancedLead =
    matchLen >= maxBodyWithBoth
      ? 0
      : Math.min(FILE_MATCH_LEAD_CHARS, Math.floor((maxBodyWithBoth - matchLen) / 2))
  const tailFitsLead = Math.min(
    FILE_MATCH_LEAD_CHARS,
    Math.max(0, maxBodyWithLeadingOnly - matchLen - remainingAfterMatch),
  )
  const lead = Math.max(balancedLead, tailFitsLead)

  // Keep start at 0 when the match fits comfortably near the beginning without wasting a leading ellipsis.
  let start =
    match.start <= lead + 1 && match.end <= maxChars - 1 ? 0 : Math.max(0, match.start - lead)

  if (
    start > 0 &&
    start < text.length &&
    isLowSurrogate(text.charCodeAt(start)) &&
    isHighSurrogate(text.charCodeAt(start - 1))
  ) {
    start = start < match.start ? start + 1 : start - 1
  }

  if (start > 0) {
    while (start < match.start && WHITESPACE_CHAR.test(text[start]!)) {
      start++
    }
  }

  const hasLeading = start > 0
  const available = maxChars - (hasLeading ? 1 : 0)
  let hasTrailing = text.length - start > available
  let bodyLimit = available
  if (hasTrailing && available >= 2) {
    bodyLimit = available - 1
  } else if (hasTrailing) {
    // Keep one content code unit instead of returning two adjacent ellipses when `maxChars === 2`.
    hasTrailing = false
  }

  let end = hasTrailing ? Math.min(text.length, start + bodyLimit) : text.length
  if (
    end > start &&
    end < text.length &&
    isLowSurrogate(text.charCodeAt(end)) &&
    isHighSurrogate(text.charCodeAt(end - 1))
  ) {
    end--
  }
  if (end === start && hasTrailing) {
    hasTrailing = false
    end = Math.min(text.length, start + available)
    if (
      end > start &&
      end < text.length &&
      isLowSurrogate(text.charCodeAt(end)) &&
      isHighSurrogate(text.charCodeAt(end - 1))
    ) {
      end--
    }
  }
  if (hasTrailing) {
    const minEnd = Math.min(end, match.end)
    while (end > minEnd && WHITESPACE_CHAR.test(text[end - 1]!)) {
      end--
    }
  }

  return `${hasLeading ? FILE_MATCH_ELLIPSIS : ''}${text.slice(start, end)}${hasTrailing ? FILE_MATCH_ELLIPSIS : ''}`
}

const HTML_EXTENSION = /\.html?$/i
const MARKDOWN_EXTENSION = /\.(md|markdown|mdx)$/i

/** Whether `path` names an HTML file by extension (`.html` or `.htm`). */
export function isHtmlPath(path: string): boolean {
  return HTML_EXTENSION.test(path)
}

/** Whether `path` names a Markdown file by extension (`.md`, `.markdown`, or `.mdx`). */
export function isMarkdownPath(path: string): boolean {
  return MARKDOWN_EXTENSION.test(path)
}

/** Whether a file opens in rendered Markdown preview rather than the code/source editor. */
export function isMarkdownRendered(
  path: string,
  markdownSource: boolean,
  line: number | null,
): boolean {
  return isMarkdownPath(path) && !markdownSource && line === null
}

export type FilePreviewSelection = readonly [number, number] | 'text' | null

export interface FilePreviewHeaderNoteState {
  mounted: boolean
  unavailable: boolean
}

/**
 * Mount and availability state for the file preview header's "Add note" button.
 * Omitted in rendered Markdown preview (where the selection popover handles notes) and for agent
 * or non-text files; stays stably mounted in code/source mode and becomes unavailable while no
 * line selection is active so header controls never shift when selection changes.
 */
export function filePreviewHeaderNoteState(options: {
  rendered: boolean
  isAgentFile: boolean
  contentKind: FileContent['kind'] | null | undefined
  selected: FilePreviewSelection
}): FilePreviewHeaderNoteState {
  const mounted = !options.rendered && !options.isAgentFile && options.contentKind === 'text'
  return {
    mounted,
    unavailable: !mounted || options.selected === null || options.selected === 'text',
  }
}

/** Read and write byte limit for `path`: 10 MB for HTML files, 1 MB for other text files. */
export function fileReadLimit(
  path: string,
  defaultLimit = FILE_READ_LIMIT,
  htmlLimit = HTML_PREVIEW_LIMIT,
): number {
  return isHtmlPath(path) ? htmlLimit : defaultLimit
}

/** Whether `content` is a large HTML file (> 2 MB and <= 10 MB) that shows a top warning banner. */
export function isLargeHtmlPreview(path: string, content: FileContent | null): boolean {
  return (
    content !== null &&
    content.kind === 'text' &&
    isHtmlPath(path) &&
    content.size > HTML_PREVIEW_WARN_BYTES &&
    content.size <= HTML_PREVIEW_LIMIT
  )
}

/** Number of direct entries in a FolderList, including non-expanded external symlink folders. */
export function folderEntryCount(
  list: Pick<FolderList, 'files' | 'folders' | 'externalSymlinks'>,
): number {
  return list.files.length + list.folders.length + (list.externalSymlinks?.length ?? 0)
}

function compareCodeUnit(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

function isWithinAnyFolder(entryPath: string, roots: ReadonlySet<string>): boolean {
  if (roots.has(entryPath)) return true
  for (
    let slash = entryPath.lastIndexOf('/');
    slash > 0;
    slash = entryPath.lastIndexOf('/', slash - 1)
  ) {
    if (roots.has(entryPath.slice(0, slash))) return true
  }
  return false
}

/**
 * Collects external symlink folder paths currently visible in a project's file tree, respecting
 * `hideIgnored` so links inside hidden ignored folders do not leak into the notice.
 */
export function collectVisibleExternalSymlinks(options: {
  externalSymlinks?: readonly string[]
  ignoredFolders?: readonly string[]
  hideIgnored: boolean
  folderReads?: Readonly<
    Record<string, { status?: string; externalSymlinks?: readonly string[] } | undefined>
  >
}): string[] {
  const { externalSymlinks, ignoredFolders, hideIgnored, folderReads } = options
  const ignoredRoots = new Set(ignoredFolders ?? [])
  const visible = new Set<string>()
  for (const link of externalSymlinks ?? []) {
    if (!link) continue
    if (hideIgnored && ignoredRoots.size > 0 && isWithinAnyFolder(link, ignoredRoots)) continue
    visible.add(link)
  }
  if (!hideIgnored && folderReads && ignoredRoots.size > 0) {
    for (const [folder, read] of Object.entries(folderReads)) {
      if (!read || (read.status !== undefined && read.status !== 'read')) continue
      if (!read.externalSymlinks?.length) continue
      if (!isWithinAnyFolder(folder, ignoredRoots)) continue
      for (const link of read.externalSymlinks) {
        if (link) visible.add(link)
      }
    }
  }
  return [...visible].sort(compareCodeUnit)
}

/** Splits external symlink paths into a bounded preview slice and remaining overflow count. */
export function formatExternalSymlinkPreview(
  paths: readonly string[],
  maxItems = 5,
): { visible: string[]; overflow: number } {
  if (maxItems <= 0) return { visible: [], overflow: paths.length }
  const visible = paths.slice(0, maxItems)
  return { visible, overflow: Math.max(0, paths.length - visible.length) }
}

/** 判断文件读取错误是否因为目标路径实际为文件夹。 */
export function isDirectoryReadError(error: unknown): boolean {
  if (typeof error !== 'object' || error === null || !('data' in error)) return false
  const data = (error as { data?: unknown }).data
  return (
    typeof data === 'object' &&
    data !== null &&
    (data as { reason?: unknown }).reason === 'is_directory'
  )
}

/** 主机全盘浏览快速入口目录（主目录、桌面、下载、文档、磁盘根）。 */
export interface HostFsRoot {
  label: string
  path: string
  kind: 'home' | 'desktop' | 'downloads' | 'documents' | 'drive' | 'root'
}

export interface HostFsRootsResult {
  home: string
  sep: '/' | '\\'
  roots: HostFsRoot[]
}

/** 主机全盘目录中的单条文件/文件夹元数据。 */
export interface HostFsEntry {
  name: string
  path: string
  kind: 'file' | 'dir' | 'symlink'
  targetKind?: 'file' | 'dir' | 'broken'
  size: number
  mtimeMs: number
  hidden: boolean
  readable: boolean
  writable: boolean
}

export interface HostFsListDirResult {
  path: string
  parent: string | null
  entries: HostFsEntry[]
  truncated: boolean
}

export interface HostFsStatResult extends HostFsEntry {
  mimeType?: string
  isText?: boolean
}
