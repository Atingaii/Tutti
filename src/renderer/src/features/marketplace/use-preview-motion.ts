import {
  useEffect,
  useEffectEvent,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
  type FocusEvent,
  type MouseEvent,
  type PointerEvent,
} from 'react'
import type { CommunityItem, MarketAvatarMotion } from '@shared/market-community'
import { useInView } from '@renderer/features/artifacts/use-in-view'
import { useCloudOffHere } from '@renderer/features/settings/use-cloud-off-here'
import { isPageHidden, subscribePageVisibility } from '@renderer/lib/page-visibility'
import { useHostScope, type HostScope } from '@renderer/stores/host-scope'
import { useOtherHost, useWorkspaceReadOnly } from '@renderer/stores/hosts'
import { usePrefersReducedMotion } from '@renderer/stores/settings'
import { resolveMotionArtwork } from './use-community-artwork'

interface Preview {
  scope: HostScope
  key: string
  motion: MarketAvatarMotion
}

// Only ask for a pack's animation when someone stays on the card, never for the whole grid.
export function usePreviewMotion(item?: CommunityItem) {
  const scope = useHostScope()
  const away = useWorkspaceReadOnly(scope.hostId, useOtherHost(scope.hostId))
  const disabled = useCloudOffHere()
  const ref = useRef<HTMLElement>(null)
  const visible = useInView(ref)
  const hidden = useSyncExternalStore(subscribePageVisibility, isPageHidden, () => true)
  const enabled = !usePrefersReducedMotion()
  const [hover, setHover] = useState(false)
  const [focus, setFocus] = useState(false)
  const [selected, setSelected] = useState(false)
  const [preview, setPreview] = useState<Preview>()
  const active = visible && !hidden && enabled && (hover || focus)
  // Refreshes recreate the rows. Keep the same preview unless its owner or advertised files changed.
  const key = useMemo(
    () =>
      selected && item?.avatarPack
        ? JSON.stringify([item.id, item.version, item.avatarPack.sample])
        : null,
    [selected, item],
  )
  const current = preview?.scope === scope && preview.key === key ? preview : undefined
  const allowed = item?.avatarPack && !disabled && !away

  // Directory tags are optional, even on packs that contain animation data.
  useEffect(() => {
    if (!allowed || !active || selected) return
    const timer = window.setTimeout(() => setSelected(true), focus ? 0 : 220)
    return () => clearTimeout(timer)
  }, [allowed, active, focus, selected])

  const readListing = useEffectEvent(() => item)
  useEffect(() => {
    if (!key || !visible || hidden || !enabled || !allowed || current) return
    const listing = readListing()
    if (!listing?.version) return
    const { id, version } = listing
    let disposed = false
    let stop: (() => void) | undefined
    void scope.request('market.communityAvatarMotion', { id, version }).then(
      (motion) => {
        if (!disposed)
          stop = resolveMotionArtwork(scope, listing, motion, (resolved) =>
            setPreview({ scope, key, motion: resolved }),
          )
      },
      () => {}, // A pre-motion host keeps the state images.
    )
    return () => {
      disposed = true
      stop?.()
    }
  }, [scope, key, allowed, hidden, visible, enabled, current])

  return {
    active,
    motion: allowed && enabled ? (current?.motion ?? null) : null,
    events: {
      ref,
      onPointerEnter: (event: PointerEvent<HTMLElement>) => {
        if (event.pointerType !== 'touch') setHover(true)
      },
      // Touch browsers do not always focus the button that was tapped.
      onClickCapture: (event: MouseEvent<HTMLElement>) => {
        if (event.target instanceof Element && event.target.closest('.mx-ap-card__stage'))
          setSelected(true)
      },
      onPointerLeave: () => setHover(false),
      onFocusCapture: () => setFocus(true),
      onBlurCapture: (e: FocusEvent<HTMLElement>) => {
        if (!(e.relatedTarget instanceof Node) || !e.currentTarget.contains(e.relatedTarget))
          setFocus(false)
      },
    },
  }
}
