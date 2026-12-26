import { lazy, Suspense, useEffect, useMemo, useState } from 'react'
import { LayoutTable01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import {
  cardDescription,
  cardName,
  type CardPreview,
  type InstalledCard,
} from '@shared/market-cards'
import { communityDescription, communityName, type CommunityItem } from '@shared/market-community'
import { Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import { Skeleton } from '@renderer/components/ui/skeleton'
import { toast } from '@renderer/components/ui/toast'
import { errorMessage } from '@renderer/lib/host'
import { useHostScope } from '@renderer/stores/host-scope'
import { useHostName } from '@renderer/stores/window-host'
import { useViewStore } from '@renderer/stores/view'
import {
  cardPage,
  cardPreview,
  installCard,
  installCardFolder,
  loadCards,
  removeCard,
  setCardEnabled,
  useHostCards,
} from '@renderer/stores/market-cards'
import type { CommunityPages } from '@renderer/stores/marketplace'
import { CatalogCard } from './catalog-card'
import { usePickFolder, useShowsPublished } from './published-hooks'

const Preview = lazy(() => import('../session/reply-cards/reply-card'))
const Publish = lazy(() =>
  import('./publish-dialogs').then((m) => ({ default: m.PublishFolderDialog })),
)

type Picked =
  | { kind: 'listing'; item: CommunityItem }
  | { kind: 'installed' | 'remove'; card: InstalledCard }
  | { kind: 'folder' | 'publish'; path: string }

export default function CardLibrary({
  page,
  query,
  origin,
}: {
  page?: CommunityPages
  query: string
  origin: 'all' | 'official' | 'community' | 'tutti'
}) {
  const { t, i18n } = useTranslation('marketplace')
  const { hostId, useMarketplaceStore } = useHostScope()
  const hostName = useHostName()
  const list = useHostCards(hostId)
  const supportsCards = list?.waiting != null
  const canPublish = useShowsPublished()
  const pick = usePickFolder()
  const [choice, setChoice] = useState<Picked | null>()
  const [busy, setBusy] = useState(false)
  const [problem, setProblem] = useState<string | null>(null)
  const [loadedPreview, setPreview] = useState<{ for: Picked; result: CardPreview } | null>(null)
  const requested = useViewStore((s) =>
    s.main.kind === 'marketplace' ? s.main.cardRef : undefined,
  )
  const locale = i18n.language
  const installed = useMemo(() => new Map(list?.cards.map((card) => [card.ref, card])), [list])
  useEffect(() => {
    void loadCards(hostId)
  }, [hostId])
  const selection = useMemo<Picked | null>(() => {
    if (choice !== undefined) return choice
    const card = requested && installed.get(requested)
    return card ? { kind: 'installed', card } : null
  }, [choice, requested, installed])
  const preview = loadedPreview?.for === selection ? loadedPreview.result : null
  const select = (next: Picked | null) => {
    setChoice(next)
    setPreview(null)
    setProblem(null)
  }
  useEffect(() => {
    let live = true
    if (!selection) return
    const read = async () => {
      if (selection.kind === 'installed') {
        const found = await cardPage(hostId, selection.card)
        return found && { ...found, sample: selection.card.sample }
      }
      if (selection.kind === 'listing') {
        const { id, version } = selection.item
        if (!version) return null
        const found = await cardPreview(hostId, id, version)
        if (found?.version !== version) return null
        return found
      }
      return null
    }
    if (selection.kind !== 'listing' && selection.kind !== 'installed') return
    void read().then(
      (found) => {
        if (!live) return
        if (found) setPreview({ for: selection, result: found })
        else setProblem(t('cardLibrary.unavailable'))
      },
      (error: unknown) => {
        if (live) setProblem(errorMessage(error))
      },
    )
    return () => {
      live = false
    }
  }, [selection, hostId, t])

  const term = query.trim().toLowerCase()
  const matches = (...words: (string | null)[]) => words.join(' ').toLowerCase().includes(term)
  const cards =
    list?.cards.filter((card) => {
      if (origin === 'tutti' && card.source.kind !== 'local') return false
      if (origin === 'official' || origin === 'community') {
        const entry = page?.items.find(
          (row) => card.source.kind === 'marketplace' && row.id === card.source.listingId,
        )
        if (!entry || entry.official !== (origin === 'official')) return false
      }
      return matches(card.ref, cardName(card, locale), cardDescription(card, locale))
    }) ?? []
  const listings =
    origin === 'tutti'
      ? []
      : (page?.items.filter(
          (item) =>
            item.kind === 'card' &&
            (origin === 'all' || item.official === (origin === 'official')) &&
            matches(
              item.handle,
              item.slug,
              communityName(item, locale),
              communityDescription(item, locale),
            ),
        ) ?? [])
  const selected = selection && 'card' in selection ? selection.card : null
  const item = selection?.kind === 'listing' ? selection.item : null
  const ref = selected?.ref ?? (item ? `${item.handle}/${item.slug}` : '')
  const current = installed.get(ref)
  const name = selected
    ? cardName(selected, locale)
    : item
      ? communityName(item, locale)
      : t('cardLibrary.folder')
  const removing = selection?.kind === 'remove'
  const picking = selection?.kind === 'folder'
  const loaded = list !== null && !page?.loading
  const reload = () => {
    void loadCards(hostId)
    void useMarketplaceStore.getState().loadCommunity({ kind: 'card' }, true)
  }
  const act = async (work: () => Promise<unknown>) => {
    if (busy) return
    setBusy(true)
    setProblem(null)
    try {
      await work()
      select(null)
      toast(t('cardLibrary.saved'))
    } catch (failure) {
      setProblem(errorMessage(failure))
    } finally {
      setBusy(false)
    }
  }
  const choose = () =>
    void pick().then(
      (path) => {
        if (path) select({ kind: 'folder', path })
      },
      (error: unknown) => toast(errorMessage(error), undefined, { tone: 'warning' }),
    )
  const tile = (
    <span className="grid size-10 shrink-0 place-items-center rounded-xl bg-info-tint text-info">
      <Icon icon={LayoutTable01Icon} size={21} />
    </span>
  )

  return (
    <div className="flex flex-col gap-6">
      <section className="mx-sec">
        <div className="mx-sechead flex-wrap">
          <h2>{t('cardLibrary.kept')}</h2>
          <span className="mx-sechead__sub">{hostName(hostId)}</span>
          <Button
            className="ms-auto"
            size="sm"
            variant="outline"
            disabled={!supportsCards}
            onClick={choose}
          >
            {t('cardLibrary.folder')}
          </Button>
        </div>
        {!list ? (
          <Skeleton className="h-20" />
        ) : !supportsCards ? (
          <div className="flex items-center justify-between gap-3 text-small text-secondary">
            {t('cardLibrary.older')}
            <Button size="sm" variant="outline" onClick={reload}>
              {t('cardLibrary.retry')}
            </Button>
          </div>
        ) : cards.length ? (
          <div className="mx-grid">
            {cards.map((card) => {
              const open = () => select({ kind: 'installed', card })
              return (
                <CatalogCard
                  key={card.ref}
                  name={cardName(card, locale)}
                  tile={tile}
                  verified={null}
                  publisher={card.ref}
                  description={cardDescription(card, locale)}
                  kindLabel={card.enabled ? t('cardLibrary.on') : t('cardLibrary.off')}
                  onOpen={open}
                  action={
                    <Button variant="outline" size="sm" onClick={open}>
                      {t('cardLibrary.manage')}
                    </Button>
                  }
                />
              )
            })}
          </div>
        ) : (
          <p className="text-small text-secondary">
            {t(term ? 'cardLibrary.noResults' : 'cardLibrary.empty')}
          </p>
        )}
      </section>
      {origin !== 'tutti' && (
        <section className="mx-sec">
          <div className="mx-sechead">
            <h2>{t('cardLibrary.browse')}</h2>
          </div>
          {!loaded && !listings.length ? (
            <Skeleton className="h-24" />
          ) : (
            <div className="mx-grid">
              {listings.map((row) => {
                const open = () => select({ kind: 'listing', item: row })
                const known = installed.get(`${row.handle}/${row.slug}`)
                return (
                  <CatalogCard
                    key={row.id}
                    tile={tile}
                    verified={null}
                    name={communityName(row, locale)}
                    publisher={row.official ? 'Kettu' : `@${row.handle}`}
                    kindLabel={row.version}
                    description={communityDescription(row, locale)}
                    onOpen={open}
                    action={
                      <Button size="sm" variant="outline" disabled={!supportsCards} onClick={open}>
                        {known && known.version !== row.version
                          ? t('cardLibrary.update')
                          : t('cardLibrary.view')}
                      </Button>
                    }
                  />
                )
              })}
            </div>
          )}
          {loaded && !listings.length && !page?.error && (
            <p className="text-small text-secondary">{t('cardLibrary.noResults')}</p>
          )}
          {page?.error && (
            <div role="alert" className="flex items-center gap-2 text-small text-secondary">
              {page.error}{' '}
              <Button size="sm" variant="outline" onClick={reload}>
                {t('cardLibrary.retry')}
              </Button>
            </div>
          )}
          {page?.next && (
            <Button
              variant="ghost"
              disabled={page.loading}
              onClick={() =>
                void useMarketplaceStore.getState().loadMoreCommunity({ kind: 'card' })
              }
            >
              {t('cardLibrary.more')}
            </Button>
          )}
        </section>
      )}
      {selection?.kind === 'publish' ? (
        <Suspense fallback={null}>
          <Publish choice={{ path: selection.path, draftId: null }} onClose={() => select(null)} />
        </Suspense>
      ) : (
        selection && (
          <Dialog
            open
            onOpenChange={(open) => {
              if (!open && !busy) select(null)
            }}
          >
            <DialogContent>
              <DialogHeader>
                <DialogTitle>{removing ? t('cardLibrary.removeName', { name }) : name}</DialogTitle>
                <DialogDescription className="break-words">
                  {picking
                    ? selection.path
                    : `${ref} · ${selected?.version ?? item?.version ?? ''} · ${hostName(hostId)}`}
                </DialogDescription>
              </DialogHeader>
              {removing ? (
                <p className="text-small text-secondary">{t('cardLibrary.removeHelp')}</p>
              ) : picking ? (
                <p className="text-small text-secondary">
                  {t('cardLibrary.consent', { host: hostName(hostId) })}
                </p>
              ) : (
                <div className="max-h-[55dvh] overflow-auto">
                  {preview ? (
                    <Suspense fallback={<Skeleton className="h-32" />}>
                      <Preview
                        name={ref}
                        source={preview.sample}
                        page={preview.page}
                        done
                        sessionId={null}
                      />
                    </Suspense>
                  ) : (
                    !problem && <Skeleton className="h-32" />
                  )}
                </div>
              )}
              {item && (
                <p className="text-small text-secondary">
                  {t('cardLibrary.consent', { host: hostName(hostId) })}
                </p>
              )}
              {problem && (
                <p role="alert" className="text-small text-danger">
                  {problem}
                </p>
              )}
              <DialogFooter className="flex-wrap">
                {picking && (
                  <Button
                    disabled={busy}
                    onClick={() =>
                      void act(async () => {
                        const result = await installCardFolder(hostId, selection.path)
                        if (!result.ok)
                          throw new Error(
                            result.problems[0]?.message ?? t('cardLibrary.unavailable'),
                          )
                      })
                    }
                  >
                    {t('cardLibrary.install')}
                  </Button>
                )}
                {item && (!current || current.version !== item.version) && (
                  <Button
                    disabled={busy || !preview || !supportsCards}
                    onClick={() => {
                      if (preview)
                        void act(() =>
                          installCard(hostId, item.id, { version: preview.version, ref }),
                        )
                    }}
                  >
                    {current ? t('cardLibrary.update') : t('cardLibrary.install')}
                  </Button>
                )}
                {selected && !removing && (
                  <>
                    {selected.folder && canPublish && (
                      <Button
                        variant="outline"
                        disabled={busy}
                        onClick={() => select({ kind: 'publish', path: selected.folder! })}
                      >
                        {t('cardLibrary.publish')}
                      </Button>
                    )}
                    <Button
                      variant="outline"
                      disabled={busy}
                      onClick={() => select({ kind: 'remove', card: selected })}
                    >
                      {t('cardLibrary.remove')}
                    </Button>
                    <Button
                      disabled={busy}
                      onClick={() =>
                        void act(() => setCardEnabled(hostId, selected.ref, !selected.enabled))
                      }
                    >
                      {selected.enabled ? t('cardLibrary.disable') : t('cardLibrary.enable')}
                    </Button>
                  </>
                )}
                {selected && removing && (
                  <Button
                    variant="destructive"
                    disabled={busy}
                    onClick={() => void act(() => removeCard(hostId, selected.ref))}
                  >
                    {t('cardLibrary.remove')}
                  </Button>
                )}
              </DialogFooter>
            </DialogContent>
          </Dialog>
        )
      )}
    </div>
  )
}
