// Marketplace Appearance & Bot Avatar Packs views:
// - Sub-filter bar (All / Themes / Bot avatars) under Marketplace › Appearance
// - 3-column interactive 5-state AvatarPackCard (Discover & Installed)
// - Interactive 5-state Pack Detail dialog with 56/38/22px scale comparison
// - Centered 2-column Apply to a Bot card picker dialog (v3 card-pick rule)

import { useEffect, useMemo, useState, type CSSProperties, type ReactNode } from 'react'
import {
  Delete02Icon,
  FolderOpenIcon,
  InformationCircleIcon,
  PlusSignIcon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import {
  AVATAR_PACK_STATES,
  resolveAvatarLocalizedName,
  type AvatarPackAvatar,
  type AvatarPackState,
  type MarketAvatarPackSample,
  type InstalledAvatarPack,
} from '@shared/avatar-packs'
import type { BotAvatarPalette } from '@shared/bots'
import type { CommunityItem } from '@shared/market-community'
import { Icon } from '@renderer/components/affect/app-shell'
import { Button } from '@renderer/components/affect/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import { toast } from '@renderer/components/ui/toast'
import { BotAvatar } from '@renderer/features/bots/bot-avatar'
import { BotFigureMark } from '@renderer/features/bots/bot-figure'
import { usePackImage } from '@renderer/features/bots/use-pack-image'
import { errorMessage } from '@renderer/lib/host'
import { isWeb } from '@renderer/lib/platform'
import {
  avatarPackHostKey,
  EMPTY_AVATAR_PACKS,
  useAvatarPacksStore,
} from '@renderer/stores/avatar-packs'
import { useBotsStore } from '@renderer/stores/bots'
import { useHostName } from '@renderer/stores/window-host'
import { useHostScope } from '@renderer/stores/host-scope'
import { openBotEditor, setMarketplaceTab } from '@renderer/stores/view'
import { formatPublisherLabel } from './discover-model'
import { GetPill } from './discover-views'
import { PublisherField } from './market-card'
import { useCommunityArtwork } from './use-community-artwork'
import { matchesText } from './model'
import './avatar-packs.css'

const TINTED_STYLE: Record<BotAvatarPalette, CSSProperties> = {
  fox: { backgroundColor: 'var(--bot-avatar-fox-bg)', color: 'var(--bot-avatar-fox-fg)' },
  slate: { backgroundColor: 'var(--bot-avatar-slate-bg)', color: 'var(--bot-avatar-slate-fg)' },
  sage: { backgroundColor: 'var(--bot-avatar-sage-bg)', color: 'var(--bot-avatar-sage-fg)' },
  indigo: { backgroundColor: 'var(--bot-avatar-indigo-bg)', color: 'var(--bot-avatar-indigo-fg)' },
  amber: { backgroundColor: 'var(--bot-avatar-amber-bg)', color: 'var(--bot-avatar-amber-fg)' },
  rose: { backgroundColor: 'var(--bot-avatar-rose-bg)', color: 'var(--bot-avatar-rose-fg)' },
  cyan: { backgroundColor: 'var(--bot-avatar-cyan-bg)', color: 'var(--bot-avatar-cyan-fg)' },
  plum: { backgroundColor: 'var(--bot-avatar-plum-bg)', color: 'var(--bot-avatar-plum-fg)' },
}

function PackAvatarThumb({
  pack,
  avatar,
  state,
  size = 46,
  hostId = null,
  showMark = true,
}: {
  pack: InstalledAvatarPack
  avatar: AvatarPackAvatar
  state: AvatarPackState
  size?: number
  hostId?: string | null
  showMark?: boolean
}) {
  const { ref, src } = usePackImage(hostId, pack, avatar, state)
  const style: CSSProperties = {
    ...(avatar.mode === 'tinted'
      ? TINTED_STYLE[avatar.defaultPalette ?? 'indigo']
      : TINTED_STYLE.slate),
    ['--ap-sz' as string]: `${size}px`,
  }

  return (
    <span
      ref={ref}
      className="mx-ap-tile"
      style={style}
      data-paused={state === 'paused' ? 'true' : undefined}
    >
      {src ? <img src={src} alt={avatar.name} draggable={false} /> : null}
      {showMark && size >= 28 && state !== 'idle' && (
        <span className="kbf" data-state={state} data-marks="">
          <BotFigureMark state={state} />
        </span>
      )}
    </span>
  )
}

function MarketSampleThumb({
  publicVersion,
  listing,
  avatar,
  state,
}: {
  publicVersion?: string
  listing: string
  avatar: MarketAvatarPackSample
  state: AvatarPackState
}) {
  const { t } = useTranslation('marketplace')
  const asset = avatar.states[state] ?? avatar.states.idle
  const { ref, url, failed, retry } = useCommunityArtwork(
    { id: listing, artworkHash: asset?.sha256 },
    asset?.type,
    publicVersion,
  )
  const [broken, setBroken] = useState<string | null>(null)
  const style =
    avatar.mode === 'tinted' ? TINTED_STYLE[avatar.palette ?? 'indigo'] : TINTED_STYLE.slate
  const label = t('appearance.retrySample', { name: avatar.name })
  return (
    <span
      ref={ref}
      className="mx-ap-tile"
      style={style}
      title={avatar.name}
      data-paused={state === 'paused' || undefined}
    >
      {url && broken !== url ? (
        <img
          src={url}
          alt={avatar.name}
          draggable={false}
          decoding="async"
          onError={() => setBroken(url)}
        />
      ) : failed || (url && broken === url) ? (
        <button
          type="button"
          className="mx-ap-retry"
          aria-label={label}
          title={label}
          onClick={() => {
            setBroken(null)
            retry()
          }}
        >
          {t('appearance.retry')}
        </button>
      ) : (
        <span className="mx-ap-loading" aria-hidden="true" />
      )}
    </span>
  )
}

function StateDotsBar({
  value,
  onChange,
  compact = true,
  states = AVATAR_PACK_STATES,
}: {
  value: AvatarPackState
  onChange: (next: AvatarPackState) => void
  compact?: boolean
  states?: readonly AvatarPackState[]
}) {
  const { t } = useTranslation('marketplace')
  return (
    <div className="mx-ap-sdots" role="group" aria-label={t('appearance.previewStates')}>
      {states.map((st) => (
        <button
          key={st}
          type="button"
          className="mx-ap-sdot"
          data-st={st}
          aria-pressed={value === st}
          aria-label={t(`appearance.states.${st}`)}
          title={t(`appearance.states.${st}`)}
          onClick={() => onChange(st)}
        >
          <i aria-hidden="true" />
          <span>
            {compact && st === 'needs'
              ? t('appearance.states.needsShort')
              : t(`appearance.states.${st}`)}
          </span>
        </button>
      ))}
    </div>
  )
}

/** 3-column visual card for an installed Bot avatar pack with live 5-state expression preview. */
export function InstalledAvatarPackCard({
  pack,
  usedCount,
  hostId,
  onOpenDetail,
  onApply,
  onRemove,
}: {
  pack: InstalledAvatarPack
  usedCount: number
  hostId: string | null
  onOpenDetail: () => void
  onApply: () => void
  onRemove: () => void
}) {
  const { t } = useTranslation('marketplace')
  const [previewState, setPreviewState] = useState<AvatarPackState>('idle')
  const sample = pack.avatars.slice(0, 4)

  const meta =
    usedCount > 0
      ? t('appearance.usedByBots', { count: usedCount, avatars: pack.avatars.length })
      : t('appearance.unusedPack', { avatars: pack.avatars.length, states: pack.states.length })

  return (
    <article className="mx-ap-card">
      <div className="mx-ap-card__stage">
        <div className="mx-ap-card__strip">
          {sample.map((av) => (
            <PackAvatarThumb
              key={av.id}
              pack={pack}
              avatar={av}
              state={previewState}
              size={46}
              hostId={hostId}
            />
          ))}
        </div>
        <div className="mx-ap-card__states">
          <StateDotsBar value={previewState} onChange={setPreviewState} compact />
        </div>
      </div>
      <div className="mx-ap-card__body">
        <div className="mx-ap-card__head">
          <button type="button" className="mx-ap-card__title" onClick={onOpenDetail}>
            {pack.name}
          </button>
          <GetPill
            state="use"
            label={t('appearance.apply')}
            ariaLabel={`${t('appearance.apply')} ${pack.name}`}
            onClick={onApply}
          />
        </div>
        {pack.description && <div className="mx-ap-card__desc">{pack.description}</div>}
        <div className="mx-ap-card__meta">
          <span>{meta}</span>
          <button
            type="button"
            className="inline-flex items-center gap-1 text-(--text-tertiary) hover:text-(--danger)"
            title={t('appearance.removePack')}
            onClick={onRemove}
          >
            <Icon icon={Delete02Icon} size={13} />
          </button>
        </div>
      </div>
    </article>
  )
}

/** 3-column visual card for a Marketplace community avatar-pack listing before or after install. */
export function CommunityAvatarPackCard({
  item,
  installedPack,
  busy,
  onInstall,
  onOpenInstalled,
}: {
  item: CommunityItem
  installedPack: InstalledAvatarPack | undefined
  busy: boolean
  onInstall?: () => void
  onOpenInstalled: () => void
}) {
  const { t } = useTranslation('marketplace')
  const [previewState, setPreviewState] = useState<AvatarPackState>('idle')
  const { hostId } = useHostScope()
  const summary = item.avatarPack ?? item.publicAvatarPack
  const sampleCount = summary?.count ?? 0
  const stateCount = summary?.states?.length ?? 1

  return (
    <article className="mx-ap-card">
      <div className="mx-ap-card__stage">
        <div className="mx-ap-card__strip">
          {installedPack ? (
            installedPack.avatars
              .slice(0, 4)
              .map((av) => (
                <PackAvatarThumb
                  key={av.id}
                  pack={installedPack}
                  hostId={hostId}
                  avatar={av}
                  state={previewState}
                  size={46}
                />
              ))
          ) : !summary?.sample?.length ? (
            <span className="col-span-full text-small text-secondary">
              {t('multi.packPreview')}
            </span>
          ) : (
            summary.sample
              .slice(0, 4)
              .map((av) => (
                <MarketSampleThumb
                  publicVersion={item.avatarPack ? undefined : (item.version ?? undefined)}
                  key={av.id}
                  listing={item.id}
                  avatar={av}
                  state={previewState}
                />
              ))
          )}
        </div>
        {installedPack || (summary?.sample.length && stateCount > 1) ? (
          <div className="mx-ap-card__states">
            <StateDotsBar
              value={previewState}
              onChange={setPreviewState}
              compact
              states={installedPack?.states ?? summary?.states}
            />
          </div>
        ) : null}
      </div>
      <div className="mx-ap-card__body">
        <div className="mx-ap-card__head">
          <span className="mx-ap-card__title" style={{ cursor: 'default', textDecoration: 'none' }}>
            {item.name}
          </span>
          {installedPack ? (
            <GetPill
              state="use"
              label={t('appearance.useInBots')}
              ariaLabel={`${t('appearance.useInBots')} ${item.name}`}
              onClick={onOpenInstalled}
            />
          ) : !onInstall && !busy ? (
            <span className="text-small text-secondary">{t('multi.preview')}</span>
          ) : (
            <GetPill
              state={busy ? 'busy' : 'install'}
              label={busy ? t('row.installing') : t('row.install')}
              ariaLabel={`${busy ? t('row.installing') : t('row.install')} ${item.name}`}
              onClick={() => onInstall?.()}
            />
          )}
        </div>
        {item.description && <div className="mx-ap-card__desc">{item.description}</div>}
        <div className="mx-ap-card__meta">
          <span>
            <PublisherField
              name={formatPublisherLabel(item.handle, item.official)}
              verified={item.official}
              size={12}
            />
            {' · '}
            {summary
              ? t('appearance.packFacts', { avatars: sampleCount, states: stateCount })
              : item.version}
          </span>
        </div>
      </div>
    </article>
  )
}

/** Interactive 5-state detail & scale inspection dialog for an installed Bot avatar pack. */
function AvatarPackDetailDialog({
  pack,
  hostId,
  open,
  onOpenChange,
  onPickToApply,
}: {
  pack: InstalledAvatarPack | null
  hostId: string | null
  open: boolean
  onOpenChange: (open: boolean) => void
  onPickToApply: (avatar: AvatarPackAvatar) => void
}) {
  const { t, i18n } = useTranslation('marketplace')
  const [state, setState] = useState<AvatarPackState>('working')
  const [selectedId, setSelectedId] = useState<string | null>(null)

  if (!pack) return null
  const activeAvatar = pack.avatars.find((a) => a.id === selectedId) ?? pack.avatars[0]!
  const activeName = resolveAvatarLocalizedName(
    activeAvatar.name,
    activeAvatar.locales,
    i18n.language,
  )

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-[660px]">
        <DialogHeader>
          <DialogTitle>{pack.name}</DialogTitle>
          <DialogDescription>
            {pack.description ||
              t('appearance.packFacts', {
                avatars: pack.avatars.length,
                states: pack.states.length,
              })}
          </DialogDescription>
        </DialogHeader>

        <div className="mx-ap-stage">
          <div className="mx-ap-stage__bar">
            <StateDotsBar value={state} onChange={setState} compact={false} />
            <span className="text-caption text-(--text-tertiary)">
              {t('appearance.clickToInspect')}
            </span>
          </div>
          <div className="mx-ap-stage__grid">
            {pack.avatars.map((av) => {
              const nm = resolveAvatarLocalizedName(av.name, av.locales, i18n.language)
              return (
                <button
                  key={av.id}
                  type="button"
                  className="mx-ap-char"
                  data-selected={av.id === activeAvatar.id ? 'true' : undefined}
                  onClick={() => setSelectedId(av.id)}
                >
                  <PackAvatarThumb
                    pack={pack}
                    avatar={av}
                    state={state}
                    size={54}
                    hostId={hostId}
                  />
                  <span className="mx-ap-char__name">{nm}</span>
                </button>
              )
            })}
          </div>
          <div className="mx-ap-scales">
            <span>
              {t('appearance.selectedChar')}: <b className="text-(--text-primary)">{activeName}</b>
            </span>
            <div className="mx-ap-scales__list">
              <span className="mx-ap-scales__item">
                <PackAvatarThumb
                  pack={pack}
                  avatar={activeAvatar}
                  state={state}
                  size={56}
                  hostId={hostId}
                />
                <span>56 px</span>
              </span>
              <span className="mx-ap-scales__item">
                <PackAvatarThumb
                  pack={pack}
                  avatar={activeAvatar}
                  state={state}
                  size={38}
                  hostId={hostId}
                  showMark={false}
                />
                <span>38 px</span>
              </span>
              <span className="mx-ap-scales__item">
                <PackAvatarThumb
                  pack={pack}
                  avatar={activeAvatar}
                  state={state}
                  size={22}
                  hostId={hostId}
                  showMark={false}
                />
                <span>22 px</span>
              </span>
            </div>
          </div>
        </div>

        <DialogFooter>
          <Button variant="secondary" size="sm" onClick={() => onOpenChange(false)}>
            {t('common:close', { defaultValue: 'Close' })}
          </Button>
          <Button
            variant="primary"
            size="sm"
            onClick={() => {
              onOpenChange(false)
              onPickToApply(activeAvatar)
            }}
          >
            {t('appearance.applyNamed', { name: activeName })}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

/** Centered 2-column card-pick dialog to apply a pack character to an existing Bot or create a new one. */
function ApplyAvatarToBotDialog({
  pack,
  avatar,
  hostId,
  open,
  onOpenChange,
}: {
  pack: InstalledAvatarPack | null
  avatar: AvatarPackAvatar | null
  hostId: string | null
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t, i18n } = useTranslation('marketplace')
  const botsById = useBotsStore((s) => s.byId)
  const homes = useBotsStore((s) => s.homes)
  const bots = useMemo(
    () => Object.values(botsById).filter((b) => (homes[b.id] ?? null) === hostId),
    [botsById, homes, hostId],
  )
  const applyPackAvatar = useBotsStore((s) => s.applyPackAvatar)
  const [pickedBotId, setPickedBotId] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  if (!pack || !avatar) return null
  const avatarName = resolveAvatarLocalizedName(avatar.name, avatar.locales, i18n.language)
  const pickedBot = bots.find((b) => b.id === pickedBotId) ?? bots[0] ?? null

  const apply = async () => {
    if (!pickedBot) return
    setBusy(true)
    try {
      await applyPackAvatar(
        pickedBot.id,
        pack.id,
        avatar.id,
        avatar.mode === 'tinted' ? (avatar.defaultPalette ?? 'indigo') : undefined,
      )
      toast(t('appearance.appliedToast', { avatar: avatarName, bot: pickedBot.name }))
      onOpenChange(false)
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
    } finally {
      setBusy(false)
    }
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-[520px]">
        <DialogHeader>
          <DialogTitle>{t('appearance.applyTitle', { name: avatarName })}</DialogTitle>
          <DialogDescription>
            {t('appearance.applyDesc', { pack: pack.name, count: pack.states.length })}
          </DialogDescription>
        </DialogHeader>

        <div>
          <div className="flex items-center justify-between text-caption text-(--text-secondary)">
            <span>{t('appearance.chooseBot')}</span>
            {pickedBot && (
              <span className="font-medium text-(--control-on)">{t('appearance.onePicked')}</span>
            )}
          </div>
          <div className="mx-ap-bot-cards">
            {bots.map((bot) => (
              <button
                key={bot.id}
                type="button"
                className="mx-ap-bot-card"
                data-picked={pickedBot?.id === bot.id ? 'true' : undefined}
                onClick={() => setPickedBotId(bot.id)}
              >
                <BotAvatar
                  avatar={bot.avatar}
                  name={bot.name}
                  botId={bot.id}
                  size={36}
                  surface="sidebar"
                />
                <div className="min-w-0">
                  <b>{bot.name}</b>
                  <small>@{bot.handle}</small>
                </div>
              </button>
            ))}
            <button
              type="button"
              className="mx-ap-bot-card"
              onClick={() => {
                onOpenChange(false)
                openBotEditor(null, { hostId })
              }}
            >
              <span className="grid size-9 shrink-0 place-items-center rounded-[10px] border border-dashed border-(--border-strong) text-(--text-secondary)">
                <Icon icon={PlusSignIcon} size={16} />
              </span>
              <div className="min-w-0">
                <b>{t('appearance.createNewBot')}</b>
                <small>{t('appearance.createNewBotDesc')}</small>
              </div>
            </button>
          </div>
          <p className="mt-3 text-caption text-(--text-tertiary)">
            {t('appearance.removeSafeNote')}
          </p>
        </div>

        <DialogFooter>
          <Button variant="secondary" size="sm" onClick={() => onOpenChange(false)}>
            {t('common:cancel', { defaultValue: 'Cancel' })}
          </Button>
          <Button
            variant="primary"
            size="sm"
            disabled={!pickedBot || busy}
            onClick={() => void apply()}
          >
            {pickedBot
              ? t('appearance.applyToBot', { bot: pickedBot.name })
              : t('appearance.apply')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

/** Installed › Appearance: Bot avatar packs 3-column grid (shown right under Installed Themes). */
export function InstalledAvatarPacksSection({
  query = '',
  compact = false,
}: {
  query?: string
  compact?: boolean
}) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const hKey = avatarPackHostKey(scope.hostId)
  const packs = useAvatarPacksStore((s) => s.packsByHost[hKey] ?? EMPTY_AVATAR_PACKS)

  const installFolder = useAvatarPacksStore((s) => s.installFolder)
  const remove = useAvatarPacksStore((s) => s.remove)
  const botsById = useBotsStore((s) => s.byId)
  const homes = useBotsStore((s) => s.homes)
  const bots = useMemo(
    () => Object.values(botsById).filter((b) => (homes[b.id] ?? null) === scope.hostId),
    [botsById, homes, scope.hostId],
  )

  const [detailPack, setDetailPack] = useState<InstalledAvatarPack | null>(null)
  const [applyTarget, setApplyTarget] = useState<{
    pack: InstalledAvatarPack
    avatar: AvatarPackAvatar
  } | null>(null)

  const usageCounts = useMemo(() => {
    const counts: Record<string, number> = {}
    for (const bot of bots) {
      if (bot.avatar.kind === 'pack') {
        counts[bot.avatar.packId] = (counts[bot.avatar.packId] ?? 0) + 1
      }
    }
    return counts
  }, [bots])

  const filtered = useMemo(() => {
    const q = query.trim()
    if (!q) return packs
    return packs.filter((p) => matchesText([p.name, p.description, p.id], q))
  }, [packs, query])

  const handleInstallFromFolder = async () => {
    if (isWeb || scope.hostId !== null) return
    const folder = await scope.api.dialogs.openProject()
    if (!folder) return
    try {
      const res = await installFolder(folder, scope.hostId)
      if (!res.ok) {
        toast(res.problems[0]?.message ?? t('appearance.installFailed'), undefined, {
          tone: 'warning',
        })
      } else {
        toast(t('appearance.installedToast', { name: res.pack.name }))
      }
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
    }
  }

  const handleRemove = async (pack: InstalledAvatarPack) => {
    try {
      await remove(pack.id, scope.hostId)
      toast(t('appearance.removedToast', { name: pack.name }))
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
    }
  }

  if ((compact || isWeb || scope.hostId !== null) && filtered.length === 0) return null

  return (
    <section className="mx-igroup">
      <div className="mx-group__head">
        <h2>{t('appearance.avatarPacksHeading')}</h2>
        <span className="mx-group__n">{filtered.length}</span>
        {!compact && !isWeb && scope.hostId === null && (
          <span className="mx-group__end">
            <Button
              size="sm"
              variant="secondary"
              icon={<Icon icon={FolderOpenIcon} size={14} />}
              onClick={() => void handleInstallFromFolder()}
            >
              {t('appearance.installFromFolder')}
            </Button>
          </span>
        )}
      </div>

      {filtered.length === 0 ? (
        <div className="mx-ap-note">
          <Icon icon={InformationCircleIcon} size={14} />
          <span>{t('appearance.emptyInstalled')}</span>
        </div>
      ) : (
        <>
          <div className="mx-ap-grid">
            {filtered.map((pack) => (
              <InstalledAvatarPackCard
                key={pack.id}
                pack={pack}
                usedCount={usageCounts[pack.id] ?? 0}
                hostId={scope.hostId}
                onOpenDetail={() => setDetailPack(pack)}
                onApply={() => {
                  const first = pack.avatars[0]
                  if (first) setApplyTarget({ pack, avatar: first })
                }}
                onRemove={() => void handleRemove(pack)}
              />
            ))}
          </div>
          <div className="mx-ap-note">
            <Icon icon={InformationCircleIcon} size={14} />
            <span>{t('appearance.removeSafeNote')}</span>
          </div>
        </>
      )}

      <AvatarPackDetailDialog
        pack={detailPack}
        hostId={scope.hostId}
        open={detailPack !== null}
        onOpenChange={(open) => {
          if (!open) setDetailPack(null)
        }}
        onPickToApply={(avatar) => {
          if (detailPack) setApplyTarget({ pack: detailPack, avatar })
        }}
      />

      <ApplyAvatarToBotDialog
        pack={applyTarget?.pack ?? null}
        avatar={applyTarget?.avatar ?? null}
        hostId={scope.hostId}
        open={applyTarget !== null}
        onOpenChange={(open) => {
          if (!open) setApplyTarget(null)
        }}
      />
    </section>
  )
}

export type AppearanceFilter = 'all' | 'themes' | 'avatars'

/** Discover › Appearance view with All / Themes / Bot avatars sub-filter bar. */
export function AppearanceDiscoverView({
  communityAvatarPacks,
  includeLocal,
  themesCount,
  themesContent,
  filter,
  onFilterChange,
}: {
  communityAvatarPacks: CommunityItem[]
  includeLocal: boolean
  themesCount: number
  themesContent: ReactNode
  filter?: AppearanceFilter
  onFilterChange?: (next: AppearanceFilter) => void
}) {
  const { t } = useTranslation('marketplace')
  const scope = useHostScope()
  const hKey = avatarPackHostKey(scope.hostId)
  const installedPacks = useAvatarPacksStore((s) => s.packsByHost[hKey] ?? EMPTY_AVATAR_PACKS)
  const refresh = useAvatarPacksStore((s) => s.refresh)
  const installMarketplace = useAvatarPacksStore((s) => s.installMarketplace)
  const [localSub, setLocalSub] = useState<AppearanceFilter>('all')
  const sub = filter ?? localSub
  const setSub = (next: AppearanceFilter) => {
    setLocalSub(next)
    onFilterChange?.(next)
  }
  const busy = useAvatarPacksStore((s) => s.installingByHost[hKey])
  const [detailPack, setDetailPack] = useState<InstalledAvatarPack | null>(null)
  const [applyTarget, setApplyTarget] = useState<{
    pack: InstalledAvatarPack
    avatar: AvatarPackAvatar
  } | null>(null)

  useEffect(() => {
    void refresh(scope.hostId)
  }, [scope.hostId, refresh])

  const installedByListing = useMemo(() => {
    const map = new Map<string, InstalledAvatarPack>()
    for (const p of installedPacks) {
      if (p.source.kind === 'marketplace') map.set(p.source.listingId, p)
    }
    return map
  }, [installedPacks])

  const hostName = useHostName()
  const canInstall = useAvatarPacksStore(
    (s) => s.failedByHost[hKey] === false && !s.loadingByHost[hKey],
  )
  const [confirm, setConfirm] = useState<(CommunityItem & { owner: string }) | null>(null)
  const candidate =
    canInstall && confirm?.owner === hKey
      ? communityAvatarPacks.find(
          (i) =>
            i.id === confirm?.id &&
            i.handle === confirm.handle &&
            i.version === confirm.version &&
            i.official === confirm.official,
        )
      : null
  const avatarCount = communityAvatarPacks.length || (includeLocal ? installedPacks.length : 0)
  const showAvatars = sub === 'all' || sub === 'avatars'
  const showThemes = sub === 'all' || sub === 'themes'

  const handleInstall = async (item: CommunityItem) => {
    if (!canInstall || busy?.has(item.id)) return
    setConfirm(null)
    try {
      const pack = await installMarketplace(item.id, scope.hostId, item.version ?? undefined)
      toast(t('appearance.installedToast', { name: pack.name }))
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
    }
  }

  return (
    <>
      <div className="mx-ap-subbar">
        <div className="mx-ap-subpills" role="group" aria-label={t('appearance.subFilterLabel')}>
          <button
            type="button"
            className="mx-ap-subpill"
            aria-pressed={sub === 'all'}
            onClick={() => setSub('all')}
          >
            {t('page.tabs.all')}
            <small>{themesCount + avatarCount}</small>
          </button>
          <button
            type="button"
            className="mx-ap-subpill"
            aria-pressed={sub === 'themes'}
            onClick={() => setSub('themes')}
          >
            {t('appearance.subThemes')}
            <small>{themesCount}</small>
          </button>
          <button
            type="button"
            className="mx-ap-subpill"
            aria-pressed={sub === 'avatars'}
            onClick={() => setSub('avatars')}
          >
            {t('appearance.subAvatars')}
            <small>{avatarCount}</small>
          </button>
        </div>
        <span className="mx-ap-subnote">{t('appearance.subNote')}</span>
      </div>

      {showThemes && themesContent}

      {showAvatars && (
        <section className="mx-dsec">
          <div className="mx-sechead">
            <h2>{t('appearance.avatarPacksHeading')}</h2>
            <span className="mx-sechead__n">{avatarCount}</span>
            <span className="mx-sechead__sub">{t('appearance.avatarPacksSub')}</span>
          </div>
          {communityAvatarPacks.length > 0 ? (
            <div className="mx-ap-grid">
              {communityAvatarPacks.map((item) => {
                const installed = installedByListing.get(item.id)
                return (
                  <CommunityAvatarPackCard
                    key={JSON.stringify([hKey, item.id, item.version])}
                    item={item}
                    installedPack={installed}
                    busy={busy?.has(item.id) === true}
                    onInstall={
                      canInstall && item.avatarPack && !busy?.has(item.id)
                        ? () => setConfirm({ ...item, owner: hKey })
                        : undefined
                    }
                    onOpenInstalled={() => {
                      if (installed) setDetailPack(installed)
                    }}
                  />
                )
              })}
            </div>
          ) : includeLocal && installedPacks.length > 0 ? (
            <div className="mx-ap-grid">
              {installedPacks.map((pack) => (
                <InstalledAvatarPackCard
                  key={pack.id}
                  pack={pack}
                  usedCount={0}
                  hostId={scope.hostId}
                  onOpenDetail={() => setDetailPack(pack)}
                  onApply={() => {
                    const first = pack.avatars[0]
                    if (first) setApplyTarget({ pack, avatar: first })
                  }}
                  onRemove={() => setMarketplaceTab('installed', 'themes')}
                />
              ))}
            </div>
          ) : (
            <div className="mx-ap-note">
              <Icon icon={InformationCircleIcon} size={14} />
              <span>{t('appearance.emptyDiscover')}</span>
            </div>
          )}
        </section>
      )}

      <Dialog
        open={!!candidate}
        onOpenChange={(open) => {
          if (!open) setConfirm(null)
        }}
      >
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{t('appearance.confirmPackTitle', { name: candidate?.name })}</DialogTitle>
            <DialogDescription>
              {t('appearance.confirmPackBody', {
                version: candidate?.version,
                host: hostName(scope.hostId),
                publisher: candidate
                  ? formatPublisherLabel(candidate.handle, candidate.official)
                  : '',
              })}
            </DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <Button size="sm" variant="secondary" onClick={() => setConfirm(null)}>
              {t('multi.close')}
            </Button>
            <Button
              size="sm"
              variant="primary"
              onClick={() => {
                if (candidate) void handleInstall(candidate)
              }}
            >
              {t('row.install')}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
      <AvatarPackDetailDialog
        pack={detailPack}
        hostId={scope.hostId}
        open={detailPack !== null}
        onOpenChange={(open) => {
          if (!open) setDetailPack(null)
        }}
        onPickToApply={(avatar) => {
          if (detailPack) setApplyTarget({ pack: detailPack, avatar })
        }}
      />

      <ApplyAvatarToBotDialog
        pack={applyTarget?.pack ?? null}
        avatar={applyTarget?.avatar ?? null}
        hostId={scope.hostId}
        open={applyTarget !== null}
        onOpenChange={(open) => {
          if (!open) setApplyTarget(null)
        }}
      />
    </>
  )
}
