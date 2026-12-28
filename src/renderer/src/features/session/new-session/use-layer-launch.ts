import { useEffect, useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { LayerCapability, LayerReason } from '@shared/layerfs'
import { useHostLabel } from '@renderer/features/sidebar/host-label'
import { hostAt } from '@renderer/lib/host'
import { newIntent } from '@renderer/lib/layer-launch'
import { useHostPreferenceKey, useHostDisconnected } from '@renderer/stores/hosts'
import { useProjectsStore, noProjectKey } from '@renderer/stores/projects'
import { useWorktreeChoice } from '@renderer/stores/worktree-choice'
import { shortOid } from '../worktree/worktree-icon'

export function useLayerSupport(hostId: string | null) {
  return useProjectsStore((s) => s.noProjects[noProjectKey(hostId)]?.layerfs === 'enabled')
}

export function useCapability(
  hostId: string | null,
  active: boolean,
  projectPath?: string,
  baseBranch?: string,
  head?: string | null,
) {
  const host = useHostPreferenceKey(hostId)
  const key = JSON.stringify([host, hostId, projectPath, baseBranch, head])
  const away = useHostDisconnected(hostId, active)
  const selection = useMemo(() => ({ key, active, away }), [key, active, away])
  const [attempt, check] = useState<{ selection: typeof selection }>()
  const [result, setResult] = useState<{
    selection: typeof selection
    attempt: typeof attempt
    value: LayerCapability
  }>()
  useEffect(() => {
    // A previous verification click must not launch another test mount on reselect or reconnect.
    if (!selection.active || selection.away) return
    const verify = attempt?.selection === selection
    let live = true
    const accept = (value: LayerCapability) => {
      if (live) setResult({ selection, attempt, value })
    }
    void hostAt(hostId, 'layerfs.capabilities', {
      protocol: 1,
      ...(verify ? { verify: true } : {}),
      ...(projectPath ? { projectPath } : {}),
      ...(baseBranch ? { baseBranch } : {}),
    }).then(accept, () =>
      accept({ protocol: 1, enabled: false, verified: false, reason: 'unsupported' }),
    )
    return () => {
      live = false
    }
  }, [selection, attempt, hostId, projectPath, baseBranch])
  const value =
    active && !away && result?.selection === selection && result.attempt === attempt
      ? result.value
      : null
  return { away, value, verify: () => check({ selection }) }
}

export function useLayerLaunch({
  hostId,
  projectPath,
  ordinary,
  selected,
  multiple,
  head,
}: {
  hostId: string | null
  projectPath: string | null
  ordinary: boolean
  selected: boolean
  multiple: boolean
  head?: string | null
}) {
  const { t } = useTranslation(['session', 'common'])
  const availability = useProjectsStore((s) => s.noProjects[noProjectKey(hostId)]?.layerfs)
  const supported = availability === 'enabled'
  const host = useHostLabel(hostId)
  const show = ordinary && (supported || selected)
  const picked = useWorktreeChoice((s) => (projectPath ? s.base[projectPath] : undefined))
  const denied: LayerReason | undefined = !supported
    ? 'disabled'
    : multiple
      ? 'repository'
      : undefined
  const { value, verify, away } = useCapability(
    hostId,
    selected && !denied,
    projectPath ?? undefined,
    picked,
    head,
  )
  const reason = denied ?? value?.reason
  const blocked = selected && (!value?.verified || !!reason || !value.baseOid)
  const message = away
    ? t('common:errors.hostOffline')
    : reason
      ? t(`layerfs.reason.${reason}`)
      : !value
        ? t('layerfs.checking')
        : t('layerfs.from', {
            oid: shortOid(value.baseOid ?? ''),
            branch: value.baseBranch ?? 'HEAD',
          })
  function take() {
    if (!selected || blocked || !value?.baseOid) throw new Error(message)
    return newIntent(value.baseOid, picked)
  }
  return {
    show,
    recover: ordinary && (!!availability || selected),
    selected,
    blocked,
    message,
    verify,
    canVerify: !denied && !!value,
    host,
    baseOid: value?.baseOid,
    take,
  }
}
