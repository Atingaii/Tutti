import { useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { kettuId } from '@shared/market-community'
import type { MarketListing } from '@shared/market-publish'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from '@renderer/components/ui/dialog'
import { LOCAL_SCOPE, hostScope } from '@renderer/stores/host-scope'
import { otherHosts, useHostsStore, useOtherHosts } from '@renderer/stores/hosts'
import { useHostName } from '@renderer/stores/window-host'
import { installServer, installSkill } from './actions'
import { asksFirst, oauthFlow } from './model'

type Result = 'installing' | 'done' | 'failed' | 'exists' | 'changed' | 'setup' | 'offline'
const keyOf = (host: string | null) => host ?? 'local'

/** Hosts resolve their own listing and secrets. Never forward another computer's launch spec. */
async function install(id: string | null, listing: MarketListing): Promise<Result> {
  if (
    id !== null &&
    otherHosts(useHostsStore.getState()).find((h) => h.id === id)?.connection.state !== 'online'
  )
    return 'offline'
  const scope = id === null ? LOCAL_SCOPE : hostScope(id)
  const page = await scope.request('market.communityListing', { id: listing.id })
  if (page.state !== 'listed') return 'changed'
  const current = page.listing
  if (
    current.id !== listing.id ||
    current.kind !== listing.kind ||
    current.version !== listing.version ||
    current.visibility !== 'public' ||
    current.official !== listing.official ||
    current.handle !== listing.handle ||
    current.installable === false
  )
    return 'changed'
  // Wait for the destination's settings. Defaults must not overwrite a configured install.
  const settings = scope.useSettingsStore
  if (!settings.getState().loaded) {
    await new Promise<void>((resolve) => {
      const stop = settings.subscribe((next) => {
        if (next.loaded) {
          clearTimeout(timer)
          stop()
          resolve()
        }
      })
      const timer = setTimeout(() => {
        stop()
        resolve()
      }, 8000)
    })
  }
  const state = settings.getState()
  if (!state.loaded || state.readFailed || !state.settings.cloud.enabled) return 'failed'
  const kept = state.settings.marketplace
  const key = kettuId(listing.id)
  if (current.kind === 'skill') {
    if (kept.skills.some((s) => s.id === key)) return 'exists'
    return (await installSkill(scope, { kind: 'kettu', id: listing.id }, 'all', key))
      ? 'done'
      : 'failed'
  }
  if (current.kind === 'mcp-server' && page.server && !page.bundle) {
    const server = page.server
    if (kept.mcp.some((s) => s.id === server.id)) return 'exists'
    if (oauthFlow(server.spec) || asksFirst(server.spec)) return 'setup'
    return (await installServer(scope, server, 'all', {}, { silentToast: true }))
      ? 'done'
      : 'failed'
  }
  return 'setup'
}

export function MultiInstall({ listing }: { listing: MarketListing }) {
  const { t } = useTranslation('marketplace')
  const others = useOtherHosts()
  const name = useHostName()
  const [chosen, setChosen] = useState<string[]>([])
  const [status, setStatus] = useState<Record<string, Result>>({})
  const [running, setRunning] = useState(false)
  const busy = useRef(false)
  const [open, setOpen] = useState(false)
  if (
    (others.length === 0 && !open) ||
    listing.visibility !== 'public' ||
    listing.installable === false ||
    !['skill', 'mcp-server'].includes(listing.kind)
  )
    return null
  const hosts = [
    { id: null, online: true },
    ...others.map((h) => ({ id: h.id, online: h.connection.state === 'online' })),
  ]
  const selected = hosts.filter(
    (h) =>
      h.online &&
      chosen.includes(keyOf(h.id)) &&
      !['done', 'exists', 'setup', 'changed'].includes(status[keyOf(h.id)] ?? ''),
  )
  const apply = async () => {
    if (busy.current || !selected.length) return
    busy.current = true
    setRunning(true)
    try {
      for (const h of selected) {
        const key = keyOf(h.id)
        setStatus((prev) => ({ ...prev, [key]: 'installing' }))
        const next = await install(h.id, listing).catch(() => 'failed' as const)
        setStatus((prev) => ({ ...prev, [key]: next }))
      }
    } finally {
      busy.current = false
      setRunning(false)
    }
  }
  return (
    <Dialog
      open={open}
      onOpenChange={(next) => {
        if (!busy.current) {
          setOpen(next)
          if (next) {
            setChosen([])
            setStatus({})
          }
        }
      }}
    >
      <DialogTrigger render={<Button size="sm" variant="outline" />}>
        {t('multi.title')}
      </DialogTrigger>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('multi.title')}</DialogTitle>
          <DialogDescription>
            {t('multi.confirm', {
              name: listing.name,
              version: listing.version,
              publisher: listing.handle,
            })}
          </DialogDescription>
        </DialogHeader>
        <div
          className="max-h-[45vh] overflow-auto divide-y divide-border rounded-xl border border-border"
          aria-live="polite"
        >
          {hosts.map((h) => {
            const key = keyOf(h.id)
            const result = status[key] ?? (!h.online ? 'offline' : null)
            return (
              <label
                key={key}
                className="flex min-h-12 cursor-pointer items-center gap-3 px-3 py-2 hover:bg-subtle focus-within:bg-subtle"
              >
                <input
                  type="checkbox"
                  className="shrink-0 accent-primary"
                  disabled={
                    running ||
                    !h.online ||
                    result === 'done' ||
                    result === 'exists' ||
                    result === 'setup' ||
                    result === 'changed'
                  }
                  checked={chosen.includes(key)}
                  onChange={() =>
                    setChosen((prev) =>
                      prev.includes(key) ? prev.filter((x) => x !== key) : [...prev, key],
                    )
                  }
                />
                <span className="min-w-0 flex-1 truncate text-ui">{name(h.id)}</span>
                {result && (
                  <span className="max-w-1/2 text-right text-small text-secondary">
                    {t(`multi.${result}`)}
                  </span>
                )}
              </label>
            )
          })}
        </div>
        <DialogFooter>
          <Button variant="outline" disabled={running} onClick={() => setOpen(false)}>
            {t('multi.close')}
          </Button>
          <Button disabled={!selected.length || running} onClick={() => void apply()}>
            {running ? t('install.installing') : t('multi.install', { count: selected.length })}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}
