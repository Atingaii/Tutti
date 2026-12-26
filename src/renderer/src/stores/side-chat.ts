import { useEffect } from 'react'
import { create } from 'zustand'
import { MODEL_IMAGE_TYPES, SIDE_IMAGE_LIMIT } from '@shared/attachments'
import type { AgentId, SideChatImage, SideChatView } from '@shared/thread'
import type { SideChatAskResult, SideChatImageInput } from '@shared/agent-host'
import { prepareImage } from '@renderer/features/session/composer/image-work'
import { sendOnce } from '@renderer/lib/send-once'
import { errorMessage, host, hostAt, sessionHost } from '@renderer/lib/host'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import { useProfile } from '@renderer/stores/account-preferences'
import { i18n } from '@renderer/lib/i18n'
import { useThreadsStore } from '@renderer/stores/threads'
import { closeSidePanel, toggleSideChat, useViewStore } from '@renderer/stores/view'

/** An image staged in a session's side-chat input before it is sent. */
export interface SideDraftImage {
  key: string
  name: string
  status: 'adding' | 'ready' | 'failed'
  mimeType: string | null
  size: number | null
  thumb: string | null
  pixels: { width: number; height: number } | null
  scaled: { width: number; height: number } | null
  /** Base64 bytes ready to upload on send; null while adding/failed or when referencing `blob`. */
  data: string | null
  /** Existing session blob hash when restored from a queued item or retried entry. */
  blob: string | null
  error: string | null
}

/** What is being written in a session's side chat: the question, quote, and attached images. */
export interface SideDraft {
  text: string
  quote: string | null
  images: SideDraftImage[]
  textVersion?: number
  quoteVersion?: number
}

/** Per-session overrides for side-chat questions; null fields follow the current session. */
export interface SideConfigOverride {
  agentId: AgentId | null
  model: string | null
  effort: string | null
  fast: boolean | null
}

/** Optional per-request overrides sent to `sessions.sideAsk`. */
export interface SideAskOverrides {
  model?: string
  effort?: string
  fast?: boolean
}

export const FOLLOW_SESSION_OVERRIDE: SideConfigOverride = {
  agentId: null,
  model: null,
  effort: null,
  fast: null,
}

interface SideChatStore {
  floating: Record<string, boolean>
  /** By computer, session and side chat. */
  drafts: Record<string, SideDraft>
  unsavedImages: Record<string, boolean>
  /** A side chat follows the parent settings until the user chooses an override. */
  overrides: Record<string, SideConfigOverride>
  /** Bumped to move the focus into a session's side chat input once it shows. */
  focus: Record<string, number>
  /** By session id: when the newest answer the side chat has shown ended. */
  seen: Record<string, number>
  clearSession(sessionId: string): void
}

export const useSideChatStore = create<SideChatStore>(() => ({
  floating: {},
  drafts: {},
  unsavedImages: {},
  overrides: {},
  focus: {},
  seen: {},
  clearSession(sessionId) {
    clearSideChatSession(sessionId)
  },
}))

const EMPTY: SideDraft = { text: '', quote: null, images: [] }
const IMAGE_NAME_RE = /\.(png|jpe?g|gif|webp|bmp|avif|heic|heif|tiff?)$/i
const GENERIC_PASTE_NAME_RE = /^image\.[a-z0-9]+$/i

let nextSideImageKey = 1
let nextEdit = 1

function revokeObjectUrlIfBlob(url: string | null | undefined): void {
  if (
    url &&
    url.startsWith('blob:') &&
    typeof URL !== 'undefined' &&
    typeof URL.revokeObjectURL === 'function'
  ) {
    URL.revokeObjectURL(url)
  }
}

function hasSideDraftImage(draftKey: string, key: string): boolean {
  const draft = useSideChatStore.getState().drafts[draftKey]
  return draft !== undefined && draft.images.some((img) => img.key === key)
}

export function sideDraft(draftKey: string): SideDraft {
  return useSideChatStore.getState().drafts[draftKey] ?? EMPTY
}

export function setSideDraft(draftKey: string, changes: Partial<SideDraft>): void {
  const toRevoke = new Set<string>()
  useSideChatStore.setState((s) => {
    const prev = s.drafts[draftKey]
    const next: SideDraft = { ...(prev ?? EMPTY), ...changes }
    if (changes.text !== undefined) next.textVersion = nextEdit++
    if (changes.quote !== undefined) next.quoteVersion = nextEdit++
    if (prev && changes.images !== undefined) {
      const kept = new Set(next.images.map((img) => img.thumb).filter(Boolean))
      for (const img of prev.images) {
        if (img.thumb && !kept.has(img.thumb)) toRevoke.add(img.thumb)
      }
    }
    const isEmpty = next.text === '' && next.quote === null && next.images.length === 0
    if (isEmpty) {
      if (!prev) return s
      const drafts = { ...s.drafts }
      delete drafts[draftKey]
      return { drafts }
    }
    return { drafts: { ...s.drafts, [draftKey]: next } }
  })
  for (const url of toRevoke) revokeObjectUrlIfBlob(url)
  scheduleDraft(draftKey)
}

function draftPrefix(sessionId: string): string {
  const scope = useWorkspaceStore.getState().historyScope
  const owner = useProfile.getState().profile?.account
  return (
    JSON.stringify([owner, scope?.browser, scope?.primary, sessionHost(sessionId), sessionId]) + ':'
  )
}

export function sideDraftKey(sessionId: string, chatId?: string): string {
  return draftPrefix(sessionId) + (chatId ?? 'original')
}

function activeChat(sessionId: string): SideChatView | undefined {
  return useThreadsStore.getState().replicas[sessionId]?.state?.session.sideChat
}

const draftPrefixOnDisk = 'tutti.side-draft:'
const pendingDrafts = new Map<string, ReturnType<typeof setTimeout>>()

const MAX_DRAFT_CHARS = 256 * 1024

function scheduleDraft(key: string): void {
  clearTimeout(pendingDrafts.get(key))
  pendingDrafts.set(
    key,
    setTimeout(() => flushSideDraft(key), 300),
  )
}

/** Keep small, ready images with the draft in this tab. Never persist object URLs. */
export function flushSideDraft(key: string): void {
  clearTimeout(pendingDrafts.get(key))
  pendingDrafts.delete(key)
  const { text, quote, images } = sideDraft(key)
  const storageKey = draftPrefixOnDisk + key
  const ready = images.filter((image) => image.status === 'ready')
  let unsaved = ready.length > 0
  const size = ready.reduce((n, image) => n + (image.data?.length ?? 0), 0)
  if (unsaved && size < MAX_DRAFT_CHARS) {
    const saved = ready.map(({ name, mimeType, data, blob }) => ({ name, mimeType, data, blob }))
    const value = JSON.stringify({ text, quote, images: saved })
    if (value.length <= MAX_DRAFT_CHARS) {
      try {
        sessionStorage.setItem(storageKey, value)
        unsaved = false
      } catch {
        // A text-only draft may still fit.
      }
    }
  }
  if (unsaved || !ready.length) {
    try {
      if (text || quote) sessionStorage.setItem(storageKey, JSON.stringify({ text, quote }))
      else sessionStorage.removeItem(storageKey)
    } catch {
      // Storage can be disabled.
    }
  }
  useSideChatStore.setState((state) => {
    if (!!state.unsavedImages[key] === unsaved) return state
    const unsavedImages = { ...state.unsavedImages }
    if (unsaved) unsavedImages[key] = true
    else delete unsavedImages[key]
    return { unsavedImages }
  })
}

function savedImage(image: Partial<SideDraftImage>): SideDraftImage[] {
  if (
    !image ||
    typeof image.name !== 'string' ||
    !image.mimeType ||
    !MODEL_IMAGE_TYPES.includes(image.mimeType)
  )
    return []
  const data =
    typeof image.data === 'string' && /^[A-Za-z0-9+/]+={0,2}$/.test(image.data) ? image.data : null
  const blob =
    typeof image.blob === 'string' && /^[a-f0-9]{64}$/.test(image.blob) ? image.blob : null
  if (!!data === !!blob) return []
  return [
    {
      key: `si${nextSideImageKey++}`,
      name: image.name,
      mimeType: image.mimeType,
      data,
      blob,
      status: 'ready',
      size: data ? Math.floor((data.length * 3) / 4) : null,
      thumb: data ? `data:${image.mimeType};base64,${data}` : null,
      pixels: null,
      scaled: null,
      error: null,
    },
  ]
}

export function readSideDraft(key: string): void {
  if (useSideChatStore.getState().drafts[key] || pendingDrafts.has(key)) return
  try {
    const raw = sessionStorage.getItem(draftPrefixOnDisk + key)
    if (!raw || raw.length > MAX_DRAFT_CHARS) return
    const draft = JSON.parse(raw) as Partial<SideDraft>
    if (
      typeof draft.text === 'string' &&
      (draft.quote === null || typeof draft.quote === 'string')
    ) {
      const images = Array.isArray(draft.images)
        ? draft.images.slice(0, SIDE_IMAGE_LIMIT).flatMap(savedImage)
        : []
      setSideDraft(key, { text: draft.text, quote: draft.quote, images })
    }
  } catch {
    // Ignore a damaged draft.
  }
}

if (typeof window !== 'undefined') {
  window.addEventListener('pagehide', () => {
    for (const key of pendingDrafts.keys()) flushSideDraft(key)
  })
}

/** A delayed acknowledgement must not discard edits made while the host was offline. */
export function sentSideDraft(key: string, submitted: SideDraft): void {
  const current = sideDraft(key)
  if (current === EMPTY) return
  const sentImages = new Set(submitted.images.map((image) => image.key))
  setSideDraft(key, {
    ...(current.textVersion === submitted.textVersion ? { text: '' } : {}),
    ...(current.quoteVersion === submitted.quoteVersion ? { quote: null } : {}),
    images: current.images.filter((image) => !sentImages.has(image.key)),
  })
  flushSideDraft(key)
}

export function clearSideChatSession(sessionId: string): void {
  const prefix = draftPrefix(sessionId)
  const state = useSideChatStore.getState()
  for (const key of Object.keys(state.drafts)) {
    if (!key.startsWith(prefix)) continue
    setSideDraft(key, EMPTY)
    flushSideDraft(key)
  }
  try {
    for (const key of Object.keys(sessionStorage)) {
      if (key.startsWith(draftPrefixOnDisk + prefix)) sessionStorage.removeItem(key)
    }
  } catch {
    // Nothing to remove when storage is disabled.
  }
  useSideChatStore.setState((s) => {
    const overrides = { ...s.overrides }
    const focus = { ...s.focus }
    const floating = { ...s.floating }
    const seen = { ...s.seen }
    for (const key of Object.keys(overrides)) if (key.startsWith(prefix)) delete overrides[key]
    delete focus[sessionId]
    delete floating[sessionId]
    delete seen[sessionId]
    return { overrides, focus, floating, seen }
  })
}

export function sideOverride(sessionId: string): SideConfigOverride {
  const key = sideDraftKey(sessionId, activeChat(sessionId)?.chat?.id)
  return useSideChatStore.getState().overrides[key] ?? FOLLOW_SESSION_OVERRIDE
}

export function setSideOverride(draftKey: string, changes: Partial<SideConfigOverride>): void {
  useSideChatStore.setState((s) => {
    const next: SideConfigOverride = {
      ...(s.overrides[draftKey] ?? FOLLOW_SESSION_OVERRIDE),
      ...changes,
    }
    const isEmpty =
      next.agentId === null && next.model === null && next.effort === null && next.fast === null
    if (isEmpty) {
      if (!(draftKey in s.overrides)) return s
      const overrides = { ...s.overrides }
      delete overrides[draftKey]
      return { overrides }
    }
    return { overrides: { ...s.overrides, [draftKey]: next } }
  })
}

export function resetSideOverride(draftKey: string): void {
  useSideChatStore.setState((s) => {
    if (!(draftKey in s.overrides)) return s
    const overrides = { ...s.overrides }
    delete overrides[draftKey]
    return { overrides }
  })
}

function patchSideDraftImage(
  draftKey: string,
  key: string,
  changes: Partial<SideDraftImage>,
): void {
  useSideChatStore.setState((s) => {
    const draft = s.drafts[draftKey]
    if (!draft || !draft.images.some((img) => img.key === key)) return s
    return {
      drafts: {
        ...s.drafts,
        [draftKey]: {
          ...draft,
          images: draft.images.map((img) => (img.key === key ? { ...img, ...changes } : img)),
        },
      },
    }
  })
  scheduleDraft(draftKey)
}

function bytesToBase64(buffer: ArrayBuffer): string {
  const bytes = new Uint8Array(buffer)
  let binary = ''
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000))
  }
  return btoa(binary)
}

function isImageFile(file: File): boolean {
  if (file.type === 'image/svg+xml') return false
  return file.type.startsWith('image/') || IMAGE_NAME_RE.test(file.name)
}

function nextSideImageNumber(items: readonly SideDraftImage[]): number {
  const escape = (text: string) => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
  const [before = '', after = ''] = i18n
    .t('composer:attachments.imageName', { number: '\u0000' })
    .split('\u0000')
  const pattern = new RegExp(`^${escape(before)}(\\d+)${escape(after)}$`)
  let highest = 0
  for (const item of items) {
    const match = pattern.exec(item.name)
    if (match) highest = Math.max(highest, Number(match[1]))
  }
  return highest + 1
}

/**
 * Adds pasted, dropped, or picked image files to a session's side-chat draft, reusing the main
 * composer's image worker for scaling and WebP thumbnail generation.
 */
export function attachSideImages(
  draftKey: string,
  files: readonly File[],
  options?: { pasted?: boolean },
): { added: number; skippedNonImages: number; overflow: number } {
  const imageFiles = files.filter(isImageFile)
  const skippedNonImages = files.length - imageFiles.length
  if (imageFiles.length === 0) {
    return { added: 0, skippedNonImages, overflow: 0 }
  }
  const current = sideDraft(draftKey).images
  const room = Math.max(0, SIDE_IMAGE_LIMIT - current.length)
  const taken = imageFiles.slice(0, room)
  const overflow = imageFiles.length - taken.length
  if (taken.length === 0) {
    return { added: 0, skippedNonImages, overflow }
  }
  let number = nextSideImageNumber(current)
  const added: SideDraftImage[] = taken.map((file) => {
    const useNumbered =
      options?.pasted === true || file.name === '' || GENERIC_PASTE_NAME_RE.test(file.name)
    return {
      key: `si${nextSideImageKey++}`,
      name: useNumbered
        ? i18n.t('composer:attachments.imageName', { number: number++ })
        : file.name,
      status: 'adding',
      mimeType: file.type || null,
      size: file.size,
      thumb: null,
      pixels: null,
      scaled: null,
      data: null,
      blob: null,
      error: null,
    }
  })
  setSideDraft(draftKey, { images: [...current, ...added] })
  added.forEach((item, index) => {
    const file = taken[index]!
    void prepareImage(file).then(
      (prepared) => {
        if (!hasSideDraftImage(draftKey, item.key)) {
          revokeObjectUrlIfBlob(prepared.thumb)
          return
        }
        patchSideDraftImage(draftKey, item.key, {
          status: 'ready',
          mimeType: prepared.mimeType,
          size: prepared.bytes.byteLength,
          thumb: prepared.thumb,
          pixels: { width: prepared.width, height: prepared.height },
          scaled: prepared.scaled,
          data: bytesToBase64(prepared.bytes),
          error: null,
        })
      },
      (reason: unknown) => {
        if (!hasSideDraftImage(draftKey, item.key)) return
        patchSideDraftImage(draftKey, item.key, {
          status: 'failed',
          error: errorMessage(reason),
        })
      },
    )
  })
  return { added: added.length, skippedNonImages, overflow }
}

/** Removes one staged image from a session's side-chat draft. */
export function removeSideImage(draftKey: string, key: string): void {
  const draft = sideDraft(draftKey)
  if (!draft.images.some((img) => img.key === key)) return
  setSideDraft(draftKey, { images: draft.images.filter((img) => img.key !== key) })
}

/** Restores stored side-chat images (e.g. from an unqueued item) back into the draft. */
export function restoreSideImages(
  draftKey: string,
  images: readonly SideChatImage[] | undefined,
): number {
  if (!images || images.length === 0) return 0
  const current = sideDraft(draftKey).images
  const room = Math.max(0, SIDE_IMAGE_LIMIT - current.length)
  const taken = images.slice(0, room)
  if (taken.length === 0) return images.length
  const restored: SideDraftImage[] = taken.map((img) => ({
    key: `si${nextSideImageKey++}`,
    name: img.name,
    status: 'ready',
    mimeType: img.mimeType,
    size: img.size,
    thumb: img.thumb,
    pixels: null,
    scaled: null,
    data: null,
    blob: img.blob,
    error: null,
  }))
  setSideDraft(draftKey, { images: [...current, ...restored] })
  return images.length - taken.length
}

/** Converts ready draft images into wire `SideChatImageInput` payloads. */
export function sideImageInputs(images: readonly SideDraftImage[]): SideChatImageInput[] {
  const out: SideChatImageInput[] = []
  for (const img of images) {
    if (img.status !== 'ready' || !img.mimeType) continue
    if (img.data !== null) {
      out.push({
        mimeType: img.mimeType,
        data: img.data,
        name: img.name,
        thumb: img.thumb,
      })
    } else if (img.blob !== null) {
      out.push({
        blob: img.blob,
        mimeType: img.mimeType,
        name: img.name,
        thumb: img.thumb,
      })
    }
  }
  return out
}

/** Converts stored `SideChatImage` references into wire `SideChatImageInput` payloads for retry/undo. */
export function storedImageInputs(
  images: readonly SideChatImage[] | undefined,
): SideChatImageInput[] | undefined {
  if (!images || images.length === 0) return undefined
  return images.map((img) => ({
    blob: img.blob,
    mimeType: img.mimeType,
    name: img.name,
    thumb: img.thumb,
  }))
}

export function showSideChat(sessionId: string, mode: 'window' | 'rail' | 'closed'): void {
  if (mode === 'rail') toggleSideChat(sessionId, true)
  else if (useViewStore.getState().sidePane[sessionId] === 'sideChat') closeSidePanel(sessionId)
  useSideChatStore.setState((s) => ({
    floating: { ...s.floating, [sessionId]: mode === 'window' },
    ...(mode === 'closed'
      ? {}
      : { focus: { ...s.focus, [sessionId]: (s.focus[sessionId] ?? 0) + 1 } }),
  }))
}

export function openSideChat(sessionId: string, quote?: string): void {
  const side = activeChat(sessionId)
  if (!side && useThreadsStore.getState().replicas[sessionId]?.state?.session) return
  const key = sideDraftKey(sessionId, side?.chat?.id)
  readSideDraft(key)
  if (quote !== undefined) setSideDraft(key, { quote })
  const docked = useViewStore.getState().sidePane[sessionId] === 'sideChat'
  showSideChat(sessionId, side?.chat && !docked ? 'window' : 'rail')
}

export function toggleSideChatFocus(sessionId: string, focused: boolean): void {
  const open =
    useViewStore.getState().sidePane[sessionId] === 'sideChat' ||
    useSideChatStore.getState().floating[sessionId]
  if (open && focused) showSideChat(sessionId, 'closed')
  else openSideChat(sessionId)
}

/** When the newest answered or failed side question ended; 0 for none. */
function latestAnswerEnd(side: SideChatView | null | undefined): number {
  let latest = 0
  for (const entry of side?.entries ?? []) {
    if (entry.status === 'answered' || entry.status === 'failed') {
      latest = Math.max(latest, entry.answeredAt ?? 0)
    }
  }
  return latest
}

/**
 * Whether a side question ended while the side chat was not shown, for the dot on its tab. What is
 * there when the mark first shows, and everything while the chat shows, counts as seen.
 */
export function useSideChatNews(sessionId: string | null): boolean {
  const key = sessionId ?? ''
  const latest = useThreadsStore((s) => latestAnswerEnd(s.replicas[key]?.state?.session.sideChat))
  const seen = useSideChatStore((s) => s.seen[key])
  const docked = useViewStore((s) => s.sidePane[key] === 'sideChat')
  const open = useSideChatStore((s) => docked || !!s.floating[key])
  useEffect(() => {
    if (key !== '' && (open || seen === undefined) && seen !== latest) {
      useSideChatStore.setState((s) => ({ seen: { ...s.seen, [key]: latest } }))
    }
  }, [key, open, seen, latest])
  return !open && seen !== undefined && latest > seen
}

// A late confirmation must match both the unedited draft and its most recent submission.
const submissions = new WeakMap<SideDraft, symbol>()

export function sideConfirmation(key: string, submitted: SideDraft, confirmed: () => void) {
  const token = Symbol()
  submissions.set(submitted, token)
  return () => {
    const current = sideDraft(key)
    if (submissions.get(current) !== token) return
    submissions.delete(current)
    sentSideDraft(key, current)
    confirmed()
  }
}

/** Asks a side question; while answering, queues or steers according to `mode`. */
export function askSide(
  sessionId: string,
  question: string,
  quote: string | null,
  agentId?: AgentId,
  mode?: 'queue' | 'steer',
  images?: readonly SideChatImageInput[],
  overrides?: SideAskOverrides,
  chatId = activeChat(sessionId)?.chat?.id,
  onArrived?: () => void,
): Promise<SideChatAskResult> {
  // What is answered by now counts as seen, so an answer that ends while the chat is closed or
  // the session is elsewhere shows on the button.
  const latest = latestAnswerEnd(
    useThreadsStore.getState().replicas[sessionId]?.state?.session.sideChat,
  )
  useSideChatStore.setState((s) => ({ seen: { ...s.seen, [sessionId]: latest } }))
  const hostId = sessionHost(sessionId)
  const sent = {
    sessionId,
    ...(chatId ? { chatId } : {}),
    question,
    ...(quote ? { quote } : {}),
    ...(agentId ? { agentId } : {}),
    ...(overrides?.model ? { model: overrides.model } : {}),
    ...(overrides?.effort ? { effort: overrides.effort } : {}),
    ...(overrides?.fast !== undefined ? { fast: overrides.fast } : {}),
    ...(mode ? { mode } : {}),
    ...(images && images.length > 0 ? { images: [...images] } : {}),
  }
  return sendOnce({
    place: 'side-chat',
    hostId,
    scope: sessionId,
    sent,
    onArrived,
    send: (requestId) => hostAt(hostId, 'sessions.sideAsk', { ...sent, requestId }),
  })
}

/** Removes one pending question from the session's side-chat queue. */
export function unqueueSide(sessionId: string, itemId: string): Promise<{ removed: boolean }> {
  return host('sessions.sideUnqueue', { sessionId, itemId })
}

/** Steers a queued side question into the running Codex side-chat turn, or keeps it queued. */
export function steerSide(
  sessionId: string,
  itemId: string,
): Promise<{ outcome: 'steered' | 'queued' }> {
  return host('sessions.sideSteer', { sessionId, itemId })
}

/** The question a composer text that starts with `/btw` asks; null for any other text. */
export function sideQuestionOf(text: string): string | null {
  const match = /^\/btw(?:\s+([\s\S]*))?$/.exec(text.trim())
  return match ? (match[1] ?? '').trim() : null
}
