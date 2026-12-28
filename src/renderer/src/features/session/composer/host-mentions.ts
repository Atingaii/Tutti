// Adapted from https://github.com/KettuAI/Kettu/blob/v0.1.112/src/renderer/src/features/session/composer/host-mentions.ts
import { useMemo } from 'react'
import { useTranslation } from 'react-i18next'
import { create } from 'zustand'
import {
  toClientHostId,
  toComposerHostId,
  type ComposerHostPerspective,
} from '@shared/bot-session-mentions'
import {
  countHostMentionTokens,
  filterMentionableHosts,
  HOST_MENTION_LIMIT,
  hostMentionToken,
  splitHostMentionsPrompt,
  type HostMentionRef,
  type HostMentionStatus,
  type MentionableHostRow,
  type ParsedHostMentionsPrompt,
} from '@shared/host-mentions'
import { randomId } from '@shared/random-id'
import { isHostOnline, type HostConnection } from '@shared/remote/hosts'
import { isWeb, platform } from '@renderer/lib/platform'
import { otherHosts, useHostsStore } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'
import { readDraftHostMentions, writeDraftHostMentions } from './drafts'
import { addStoredRefs } from './stored-refs'

interface HostMentionsStore {
  byDraft: Record<string, readonly HostMentionRef[]>
}

const useHostMentionsStore = create<HostMentionsStore>()(() => ({ byDraft: {} }))

const NONE: readonly HostMentionRef[] = []
const MAX_STORED_HOST_MENTIONS = 32
const TOKEN_RE = /\[\[host:([A-Za-z0-9_-]+)\]\]/g

export function draftHostMentions(draft: string): readonly HostMentionRef[] {
  return useHostMentionsStore.getState().byDraft[draft] ?? NONE
}

/** Subscribes to a composer draft's inline computer mention chips. */
export function useDraftHostMentions(draft: string): readonly HostMentionRef[] {
  return useHostMentionsStore((s) => s.byDraft[draft] ?? NONE)
}

export function setDraftHostMentions(draft: string, items: readonly HostMentionRef[]): void {
  useHostMentionsStore.setState((s) => {
    const byDraft = { ...s.byDraft }
    if (items.length > 0) byDraft[draft] = items
    else delete byDraft[draft]
    return { byDraft }
  })
  writeDraftHostMentions(draft, [...items])
}

/** Hydrates persisted computer mention chips once when a composer mounts or switches drafts. */
export function hydrateDraftHostMentions(draft: string): void {
  if (draft in useHostMentionsStore.getState().byDraft) return
  const saved = readDraftHostMentions(draft)
  if (saved.length > 0) {
    useHostMentionsStore.setState((s) => ({ byDraft: { ...s.byDraft, [draft]: saved } }))
  }
}

/** Restores inline computer mention chips after a failed send. */
export function restoreDraftHostMentions(draft: string, items: readonly HostMentionRef[]): void {
  if (items.length === 0) return
  const now = draftHostMentions(draft)
  const existing = new Set(now.map((item) => item.id))
  setDraftHostMentions(draft, [...items.filter((item) => !existing.has(item.id)), ...now])
}

function nextHostTokenId(used: ReadonlySet<string>): string {
  for (let attempt = 0; attempt < 8; attempt++) {
    const random = randomId().replace(/-/g, '').slice(0, 8)
    const id = `h${random}`
    if (!used.has(id)) return id
  }
  let n = 1
  while (used.has(`h${n}`)) n++
  return `h${n}`
}

/** Current composer host perspective used to translate host ids between client and composer host. */
export function currentHostPerspective(composerHostId: string | null): ComposerHostPerspective {
  return {
    composerHostId,
    selfHostId: useHostsStore.getState().status?.self.hostId ?? null,
  }
}

/** Splits a sent message for editing, with ids no chip already in the draft has. */
export function splitEditableHostMentions(
  text: string,
  composerHostId: string | null = null,
): ParsedHostMentionsPrompt | null {
  return splitHostMentionsPrompt(
    text,
    `${nextHostTokenId(new Set())}_`,
    currentHostPerspective(composerHostId),
  )
}

export type AddHostMentionInput = Omit<HostMentionRef, 'kind' | 'id'>

/**
 * Records a new inline computer mention chip for `draft` and returns its token (`[[host:<id>]]`),
 * or `null` when the message has already reached `HOST_MENTION_LIMIT` (8).
 */
export function addDraftHostMention(
  draft: string,
  currentText: string,
  input: AddHostMentionInput,
): string | null {
  const current = draftHostMentions(draft)
  const byId = new Map(current.map((item) => [item.id, item]))
  const activeCount = countHostMentionTokens(currentText, (id) => byId.get(id) ?? null)
  if (activeCount >= HOST_MENTION_LIMIT) return null

  const used = new Set(current.map((item) => item.id))
  const id = nextHostTokenId(used)
  const created: HostMentionRef = { kind: 'host', id, ...input }
  setDraftHostMentions(
    draft,
    addStoredRefs(current, [created], currentText, TOKEN_RE, MAX_STORED_HOST_MENTIONS),
  )
  return hostMentionToken(id)
}

/** Resolves a `HostMentionRef`'s client-perspective host id for live store lookups. */
export function hostMentionClientHost(
  ref: Pick<HostMentionRef, 'hostId' | 'clientHostId'>,
  composerHostId: string | null = null,
): string | null {
  if (ref.clientHostId !== undefined) return ref.clientHostId
  return toClientHostId(ref.hostId, currentHostPerspective(composerHostId))
}

function statusOf(connection: HostConnection | undefined): HostMentionStatus {
  if (isHostOnline(connection)) return 'online'
  return connection?.state === 'connecting' ? 'connecting' : 'offline'
}

/** Only show computers the current workspace has already discovered. Mentioning one never connects. */
export function useMentionableHosts(composerHostId: string | null, query: string | null) {
  const { t } = useTranslation('composer')
  const others = useHostsStore((s) => (query === null ? null : otherHosts(s)))
  const self = useHostsStore((s) => (query === null ? null : s.status?.self))
  const web = useWebHostStore((s) => (isWeb && query !== null ? s.host : null))
  return useMemo(() => {
    if (!others?.length || query === null) return []
    const perspective = { composerHostId, selfHostId: self?.hostId ?? null }
    const rows: MentionableHostRow[] = []
    const id = toComposerHostId(null, perspective)
    const name = web?.name || self?.name || t('place.thisComputer')
    const status = isWeb ? statusOf(web?.connection) : 'online'
    if (!isWeb || web)
      rows.push({
        name,
        platform: web?.platform ?? self?.platform ?? platform,
        hostName: self?.systemName,
        isCurrent: composerHostId === null,
        isLocal: true,
        key: 'local',
        clientHostId: null,
        hostId: id ?? null,
        status,
        selectable: id !== undefined && status === 'online',
        ...(id === undefined ? { disabledReason: 'unaddressable' } : {}),
      })
    for (const other of others) {
      if (other.connection.state === 'stopped') continue
      const status = statusOf(other.connection)
      rows.push({
        name: other.name,
        hostName: other.hostName,
        platform: other.platform,
        aliases: [other.ssh?.target, other.wsl?.distro].filter((a): a is string => !!a),
        isCurrent: composerHostId === other.id,
        isLocal: false,
        key: other.id,
        clientHostId: other.id,
        hostId:
          toComposerHostId(other.id, perspective) ??
          (composerHostId === other.id ? null : other.id),
        status,
        selectable: status === 'online',
        ...(status === 'connecting' ? { disabledReason: 'connecting' } : {}),
      })
    }
    return rows.length > 1 ? filterMentionableHosts(rows, query) : []
  }, [others, self, web, composerHostId, query, t])
}

export function useHostMentionLiveInfo(ref: HostMentionRef, composerHostId: string | null) {
  const id = hostMentionClientHost(ref, composerHostId)
  const remote = useHostsStore((s) => (id === null ? null : otherHosts(s).find((h) => h.id === id)))
  const web = useWebHostStore((s) => (isWeb && id === null ? s.host : null))
  const local = useHostsStore((s) => (id === null ? s.status?.self : null))
  const host = id === null ? (web ?? local) : remote
  return {
    name: host?.name ?? ref.name,
    platform: host?.platform ?? ref.platform,
    hostName: remote?.hostName ?? local?.systemName ?? ref.hostName,
    status: id === null && !isWeb ? 'online' : statusOf(web?.connection ?? remote?.connection),
    removed: id !== null && (!remote || remote.connection.state === 'stopped'),
  }
}
