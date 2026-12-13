import type { MemoryDraft, MemoryEntry, MemoryScope } from '@shared/memory'
import { hostAt } from '@renderer/lib/host'
import { clientPatch, saveSidebar, useProfile } from '@renderer/stores/account-preferences'
import { hostScope, LOCAL_SCOPE } from '@renderer/stores/host-scope'
import { useHostsStore } from '@renderer/stores/hosts'
import { memoryChanged, useMemoryStore } from '@renderer/stores/memory'
import { useSettingsStore } from '@renderer/stores/settings-store'
import { THIS_COMPUTER, useViewStore } from '@renderer/stores/view'
import { useWebHostStore } from '@renderer/stores/web-host'
import { workspaceWrite } from './api'

type Profile = NonNullable<ReturnType<typeof useProfile.getState>['profile']>
const scope = { layer: 'global' } as const

// A desktop's local host and independently paired SSH hosts are not account computers.
export function accountHosts(profile: Profile) {
  const hosts: { id: string | null; name: string; online: boolean }[] = []
  const status = useHostsStore.getState().status
  if (profile.primary && profile.machines.includes(profile.primary)) {
    hosts.push({
      id: null,
      name: status?.self.name ?? '',
      online: useWebHostStore.getState().host?.connection.state === 'online',
    })
  }
  for (const host of status?.hosts ?? []) {
    if (
      host.account === profile.account &&
      host.clientId &&
      profile.machines.includes(host.clientId)
    )
      hosts.push({ id: host.id, name: host.name, online: host.connection.state === 'online' })
  }
  return hosts
}

async function fingerprint(account: string, entry: MemoryDraft | null): Promise<string> {
  if (!entry) return ''
  const data = new TextEncoder().encode(
    JSON.stringify([account, entry.title, entry.description, entry.body]),
  )
  const digest = await crypto.subtle.digest('SHA-256', data)
  return Array.from(new Uint8Array(digest), (n) => n.toString(16).padStart(2, '0')).join('')
}

// A host emits its change before the account has recorded the deletion. Freeze
// replication until the index catches up, including while a failed write retries.
interface IndexEdit {
  session: string
  removed: string
  restored: string
}
const pending: IndexEdit[] = []
let indexing: Promise<void> | undefined
let revision = 0
let editing = 0

async function flushIndex(session: string) {
  while (pending.length) {
    const edit = pending[0]!
    if (edit.session !== session) {
      pending.shift()
      continue
    }
    if (!indexing) {
      const { removed, restored } = edit
      indexing = workspaceWrite('/memory-index', 'POST', { removed, restored }, session)
        .then(() => {
          if (pending[0] === edit) pending.shift()
        })
        .finally(() => {
          indexing = undefined
        })
    }
    await indexing
    if (useProfile.getState().profile?.session !== session) return
  }
}

// Preserve deletions across offline periods without uploading entry text or file names.
export async function recordGlobalEdit(
  hostId: string | null,
  layer: MemoryScope,
  before: MemoryEntry | null,
  after: MemoryEntry | null,
) {
  const owner = useProfile.getState().profile
  if (
    layer.layer !== 'global' ||
    !owner?.preferences.syncMemory ||
    !accountHosts(owner).some((h) => h.id === hostId)
  )
    return
  revision++
  editing++
  try {
    const removed = await fingerprint(owner.account, before)
    const restored = await fingerprint(owner.account, after)
    if (useProfile.getState().profile?.session !== owner.session) return
    pending.push({ session: owner.session, removed, restored })
    await flushIndex(owner.session)
  } catch {
    // The host already committed the edit. Retrying a creation would duplicate it.
    if (useProfile.getState().profile?.session === owner.session)
      useProfile.setState({ incomplete: true })
  } finally {
    editing--
    memoryChanged(hostId)
  }
}

async function replicate(owner: Profile, ids: (string | null)[], live: () => boolean) {
  const response = await workspaceWrite('/memory-index', 'POST', {}, owner.session)
  const { retired }: { retired: string[] } = await response.json()
  const deleted = new Set(retired)
  const copies = await Promise.all(
    ids.map(async (id) => {
      const entries = await hostAt(id, 'memory.list', { scope })
      const items = await Promise.all(
        entries.map(async (entry) => ({ entry, key: await fingerprint(owner.account, entry) })),
      )
      return { id, items }
    }),
  )
  const union = new Map<string, MemoryDraft>()
  for (const { items } of copies)
    for (const { key, entry } of items) {
      const { title, description, body } = entry
      if (!deleted.has(key)) union.set(key, { title, description, body })
    }
  for (const { id, items } of copies) {
    const local = new Set(items.map((i) => i.key))
    for (const [key, draft] of union) {
      if (!live()) return
      if (!local.has(key)) await hostAt(id, 'memory.save', { scope, id: null, draft })
    }
    for (const { entry, key } of items) {
      if (!live()) return
      if (!deleted.has(key)) continue
      // Never drop an entry that was edited while another machine was catching up.
      const latest = (await hostAt(id, 'memory.list', { scope })).find((e) => e.id === entry.id)
      if (latest && (await fingerprint(owner.account, latest)) === key && live())
        await hostAt(id, 'memory.remove', { scope, id: entry.id })
    }
  }
}

// Keep local desktop and manually paired machines in their own slots. Only account
// machine IDs and the sort mode are portable. Project names and paths stay on the host.
function accountSlots(owner: Profile) {
  const ids = new Map<string, string>()
  if (owner.primary && owner.machines.includes(owner.primary)) ids.set(THIS_COMPUTER, owner.primary)
  for (const host of useHostsStore.getState().status?.hosts ?? []) {
    if (host.account === owner.account && host.clientId && owner.machines.includes(host.clientId))
      ids.set(host.id, host.clientId)
  }
  return ids
}

export function startAccountSync(signal: AbortSignal): void {
  let applying = false
  let saving = 0
  const restoreLayout = (owner: Profile) => {
    const layout = owner.sidebarLayout
    if (!layout || saving) return
    const { hostOrder, projectSort } = useViewStore.getState()
    let order = hostOrder
    if (layout.machines) {
      const slots = accountSlots(owner)
      const rank = new Map(layout.machines.map((id, i) => [id, i]))
      const sorted = [...slots.keys()].sort(
        (a, b) => (rank.get(slots.get(a)!) ?? 100) - (rank.get(slots.get(b)!) ?? 100),
      )
      if (sorted.length > 1) {
        const iterator = sorted.values()
        order = [...new Set([...hostOrder, ...sorted])].map((key) =>
          slots.has(key) ? (iterator.next().value ?? key) : key,
        )
      }
    }
    const mode = layout.projectSort ?? projectSort
    if (mode === projectSort && JSON.stringify(order) === JSON.stringify(hostOrder)) return
    applying = true
    try {
      useViewStore.setState({ hostOrder: order, projectSort: mode })
    } finally {
      applying = false
    }
  }
  const stopSidebar = useViewStore.subscribe((s, p) => {
    if (applying || (s.hostOrder === p.hostOrder && s.projectSort === p.projectSort)) return
    const owner = useProfile.getState().profile
    if (!owner || signal.aborted) return
    const slots = accountSlots(owner)
    const machines = s.hostOrder.flatMap((id) => slots.get(id) ?? [])
    const patch = {
      ...(s.hostOrder !== p.hostOrder &&
        machines.length > 1 &&
        machines.length === owner.machines.length && { machines }),
      ...(s.projectSort !== p.projectSort && { projectSort: s.projectSort }),
    }
    if (!Object.keys(patch).length) return
    saving++
    void saveSidebar(patch)
      .catch(() => {
        if (!signal.aborted && useProfile.getState().profile?.session === owner.session)
          useProfile.setState({ incomplete: true })
      })
      .finally(() => {
        saving--
      })
  })
  let timer: ReturnType<typeof setTimeout> | undefined
  let running = false
  let queued = false
  let lastSettings = ''
  const schedule = () => {
    if (signal.aborted) return
    clearTimeout(timer)
    timer = setTimeout(() => void run(), 500)
  }
  async function run() {
    const owner = useProfile.getState().profile
    if (!owner || signal.aborted) return
    if (running) {
      queued = true
      return
    }
    restoreLayout(owner)
    running = true
    const ids = accountHosts(owner)
      .filter((h) => h.online)
      .map((h) => h.id)
    const live = () =>
      !signal.aborted &&
      owner === useProfile.getState().profile &&
      JSON.stringify(ids) ===
        JSON.stringify(
          accountHosts(owner)
            .filter((h) => h.online)
            .map((h) => h.id),
        )
    try {
      const current = useSettingsStore.getState()
      const patch = clientPatch(current.settings, owner.preferences)
      if (current.loaded && Object.keys(patch).length) {
        const settings = await window.tutti.settings.update(patch)
        if (live()) useSettingsStore.setState({ settings })
      }
      const { memoryEnabled, documentProjectFiles, syncMemory } = owner.preferences
      const hostSettings = JSON.stringify([ids, documentProjectFiles, memoryEnabled])
      if (
        lastSettings !== hostSettings &&
        (documentProjectFiles !== undefined || memoryEnabled !== undefined)
      ) {
        let waiting = false
        for (const id of ids) {
          if (!live()) return
          if (documentProjectFiles !== undefined) {
            const store = (id === null ? LOCAL_SCOPE : hostScope(id)).useSettingsStore.getState()
            if (store.readFailed) throw new Error('Settings unavailable')
            if (
              store.loaded &&
              store.settings.general.documentProjectFiles !== documentProjectFiles
            ) {
              const patch = { general: { documentProjectFiles } }
              if (id === null) await window.tutti.settings.update(patch)
              else await store.update(patch)
            } else if (!store.loaded) waiting = true
          }
          if (
            memoryEnabled !== undefined &&
            (await hostAt(id, 'memory.overview', undefined)).enabled !== memoryEnabled &&
            live()
          )
            await hostAt(id, 'memory.setEnabled', { enabled: memoryEnabled })
        }
        if (waiting) schedule()
        else lastSettings = hostSettings
      }
      if (syncMemory && ids.length && live()) {
        if (editing) return
        const startedAt = revision
        await flushIndex(owner.session)
        const currentIndex = () => live() && startedAt === revision && !editing
        if (currentIndex()) await replicate(owner, ids, currentIndex)
      }
      if (live()) useProfile.setState({ incomplete: false })
    } catch {
      if (live()) useProfile.setState({ incomplete: true })
    } finally {
      running = false
      if (queued) {
        queued = false
        schedule()
      }
    }
  }
  const stops = [
    stopSidebar,
    useProfile.subscribe((s, p) => {
      if (s.profile?.session !== p.profile?.session || !s.profile?.preferences.syncMemory)
        pending.length = 0
      if (s.profile !== p.profile) schedule()
    }),
    useSettingsStore.subscribe((s, p) => {
      if (s.loaded !== p.loaded) schedule()
    }),
    useMemoryStore.subscribe((s, p) => {
      if (s.changes !== p.changes) schedule()
    }),
    useHostsStore.subscribe((s, p) => {
      if (s.status?.hosts !== p.status?.hosts) {
        lastSettings = ''
        schedule()
      }
    }),
    useWebHostStore.subscribe((s, p) => {
      if (s.host?.connection.state !== p.host?.connection.state) {
        lastSettings = ''
        schedule()
      }
    }),
  ]
  const retry = setInterval(() => {
    if (useProfile.getState().incomplete) schedule()
  }, 60_000)
  signal.addEventListener(
    'abort',
    () => {
      clearTimeout(timer)
      clearInterval(retry)
      stops.forEach((stop) => stop())
    },
    { once: true },
  )
  schedule()
}
