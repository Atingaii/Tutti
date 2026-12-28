import { sortKeys } from '@shared/sort-keys'
import type { LayerStart, LayerFork, LayerSummary } from '@shared/layerfs'
import { create } from 'zustand'
import { fingerprint, mayHaveArrived } from '@shared/pending-send'
import { randomId } from '@shared/random-id'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import { hostAt } from './host'
import { sendOnce } from './send-once'
import { i18n } from './i18n'

export type LayerIntent = Pick<
  LayerStart,
  'baseOid' | 'baseBranch' | 'intentId' | 'requestId' | 'language'
>
type Receipt = { intentId: string; requestId?: string; message?: string }
type Host = string | null

const prefix = 'layer-intents.v1.'
const id = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/
const pending = new Set<string>()

export function layerStarting({ intentId }: Pick<LayerIntent, 'intentId'>) {
  return pending.has(intentId)
}

export function layerRoute() {
  const scope = useWorkspaceStore.getState().historyScope
  const current = () => {
    const active = useWorkspaceStore.getState().historyScope
    return scope?.primary === active?.primary && scope?.browser === active?.browser
  }
  return {
    current,
    check() {
      if (!current()) throw new Error(i18n.t('session:layerfs.intentChanged'))
    },
  }
}

export const useLayerReceipts = create<{ revision: number }>(() => ({ revision: 0 }))
function changed() {
  useLayerReceipts.setState((s) => ({ revision: s.revision + 1 }))
}
export function newIntent(baseOid: string, baseBranch?: string): LayerIntent {
  return {
    intentId: randomId(),
    requestId: randomId(),
    baseOid,
    ...(baseBranch ? { baseBranch } : {}),
  }
}
function slot(hostId: Host, projectPath: string) {
  const scope = useWorkspaceStore.getState().historyScope
  return prefix + fingerprint([scope?.browser, scope?.primary, hostId, projectPath]) + '.'
}

// A receipt holds no prompt, provider credentials, paths or attachment contents.
function readReceipt(intentId: string, value: string): Receipt {
  try {
    const r: unknown = JSON.parse(value)
    if (
      r &&
      typeof r === 'object' &&
      'intentId' in r &&
      r.intentId === intentId &&
      'message' in r &&
      typeof r.message === 'string' &&
      /^[a-f0-9]{16}-[a-f0-9]+$/.test(r.message)
    ) {
      const requestId =
        'requestId' in r && typeof r.requestId === 'string' && id.test(r.requestId)
          ? r.requestId
          : undefined
      return { intentId, requestId, message: r.message }
    }
  } catch {
    // A damaged value still has an intent id in its key. It can be checked but never resubmitted.
  }
  return { intentId }
}

function receipts(key: string): Receipt[] {
  const out: Receipt[] = []
  for (const k of Object.keys(localStorage)) {
    if (!k.startsWith(key)) continue
    const intentId = k.slice(key.length)
    if (!id.test(intentId)) continue
    const value = localStorage.getItem(k)
    if (value !== null) out.push(readReceipt(intentId, value))
  }
  return out
}

function known(hostId: Host, projectPath: string) {
  try {
    return receipts(slot(hostId, projectPath))
  } catch {
    // The write path below checks storage again before allowing the host call.
    return []
  }
}

export function outstanding(hostId: Host, projectPath: string): Receipt[] {
  return known(hostId, projectPath).filter((r) => !layerStarting(r))
}

function signature(hostId: Host, params: LayerStart) {
  const payload = sortKeys({ ...params, intentId: undefined, requestId: undefined })
  return fingerprint([
    hostId,
    'sessionId' in params ? 'layerfs.fork' : 'sessions.createLayerfs',
    payload,
  ])
}

// After a reload the composer can have the original draft but new random ids. Resolve an exact
// unsettled match before showing the pending session so Cancel and Retry address the same intent.
export function prepareLayer<T extends LayerStart>(hostId: Host, params: T): T {
  // An in-flight receipt is hidden from the recovery UI, but another click must still match it.
  const prior = known(hostId, params.projectPath)
  if (!prior.length || prior.some((r) => r.intentId === params.intentId)) return params
  const message = signature(hostId, params)
  const match = prior.find((r) => r.message === message)
  return match
    ? { ...params, intentId: match.intentId, requestId: match.requestId ?? params.requestId }
    : params
}

function forget(key: string) {
  try {
    localStorage.removeItem(key)
  } catch {
    /* The host remains authoritative. */
  }
  changed()
}

export async function inspectIntent(
  hostId: Host,
  projectPath: string,
  intentId: string,
  cancel = false,
) {
  const route = layerRoute()
  const key = slot(hostId, projectPath) + intentId
  const operation = await hostAt(hostId, 'layerfs.operation', { intentId })
  route.check()
  if (cancel && (!operation || operation.stage === 'reserved' || operation.stage === 'mounted')) {
    const result = await hostAt(hostId, 'layerfs.cancel', { intentId })
    route.check()
    if (result?.stage !== 'cancelled') throw new Error(i18n.t('session:layerfs.uncertain'))
    forget(key)
    return { operation: result, summary: null }
  }
  const summary =
    operation?.sessionId && !['cancelled', 'reserved', 'mounted'].includes(operation.stage)
      ? (await hostAt(hostId, 'sessions.summary', { sessionId: operation.sessionId })).summary
      : null
  route.check()
  if (
    operation?.stage === 'cancelled' ||
    (summary?.layerfs && summary.projectPath === projectPath)
  ) {
    forget(key)
    return { operation, summary }
  }
  return { operation, summary: null }
}

export async function launchLayer(hostId: Host, params: LayerStart | LayerFork) {
  const { intentId, requestId, projectPath } = params
  const route = layerRoute()
  const bucket = slot(hostId, projectPath)
  const key = bucket + intentId
  const scope = 'sessionId' in params ? 'layerfs.fork' : 'sessions.createLayerfs'
  const message = signature(hostId, params)
  if (pending.has(intentId)) throw new Error(i18n.t('session:layerfs.pending'))
  pending.add(intentId)
  try {
    let records: Receipt[]
    try {
      records = receipts(bucket)
    } catch {
      throw new Error(i18n.t('session:layerfs.receiptStorage'))
    }
    const prior = records.find((r) => r.intentId === intentId)
    // A damaged receipt cannot rule out an earlier delivery of this exact draft.
    if (!prior && records.some((r) => !r.message || r.message === message))
      throw new Error(i18n.t('session:layerfs.uncertain'))
    if (prior) {
      if (prior.message !== message || (prior.requestId && prior.requestId !== requestId))
        throw new Error(i18n.t('session:layerfs.intentChanged'))
      const { operation, summary } = await inspectIntent(hostId, projectPath, intentId)
      route.check()
      if (summary) return summary
      if (operation || !prior.requestId)
        throw new Error(
          i18n.t(
            operation?.stage === 'cancelled'
              ? 'session:layerfs.cancelled'
              : 'session:layerfs.uncertain',
          ),
        )
    }
    try {
      localStorage.setItem(key, JSON.stringify({ intentId, requestId, message }))
    } catch {
      throw new Error(i18n.t('session:layerfs.receiptStorage'))
    }
    try {
      const result = await sendOnce({
        place: 'new-session',
        hostId,
        scope,
        requestId,
        sent: params,
        send: (next) =>
          'sessionId' in params
            ? hostAt(hostId, 'layerfs.fork', { ...params, requestId: next })
            : hostAt(hostId, 'sessions.createLayerfs', { ...params, requestId: next }),
      })
      route.check()
      forget(key)
      return result
    } catch (error) {
      if (route.current() && !mayHaveArrived(error)) {
        const state = await inspectIntent(hostId, projectPath, intentId).catch(() => undefined)
        route.check()
        if (state?.summary) return state.summary
        if (state && !state.operation) forget(key)
      }
      throw error
    }
  } finally {
    pending.delete(intentId)
    changed()
  }
}

export async function forgetUnconfirmed(hostId: Host, projectPath: string, intentId: string) {
  const { operation, summary } = await inspectIntent(hostId, projectPath, intentId, true)
  if (!summary && operation?.stage !== 'cancelled')
    throw new Error(i18n.t('session:layerfs.uncertain'))
  return summary
}

export function layerLabel(value: LayerSummary) {
  if (value.phase !== 'ready') return i18n.t(`session:layerfs.phase.${value.phase}`)
  return i18n.t(
    value.fsDirty === true
      ? 'session:layerfs.unsaved'
      : value.fsDirty === false
        ? 'session:layerfs.saved'
        : 'session:layerfs.unchecked',
  )
}
