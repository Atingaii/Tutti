import { SquareLock02Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import type { Platform } from '@shared/platform'
import { useHostContext } from '@renderer/lib/host-features'
import { hostPlatform, isMac, isWeb, platform } from '@renderer/lib/platform'
import { useHostScope } from '@renderer/stores/host-scope'
import { useOtherHost } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'
import type { GroupDef, RowDef, SectionDef } from './model'
import { useComputerStatus } from './computer-section'
import { SystemPermissionControl } from './system-permissions-rows'

/**
 * Settings › System permissions (macOS desktop hosts only):
 * Full Disk Access, Accessibility, and Screen Recording status + jump to System Settings.
 */
export function useSystemPermissionsSection(): SectionDef | null {
  const { t } = useTranslation('settings')
  const scope = useHostScope()
  const remote = isWeb || scope.hostId !== null
  const onHost = useHostContext()
  const hostName = onHost.host ?? ''
  const hostParams = hostName ? onHost : {}
  const info = scope.useInfoStore((s) => s.info)
  const webPlatform = useWebHostStore((s) => s.host?.platform ?? null)
  const otherPlatform = useOtherHost(scope.hostId)?.platform ?? null
  const knownRemotePlatform = scope.hostId !== null ? otherPlatform : webPlatform
  const targetPlatform: Platform = !remote
    ? platform
    : (knownRemotePlatform ?? (isWeb ? hostPlatform() : 'linux'))

  const visible = !remote ? isMac : targetPlatform === 'darwin' && info?.computerUse === true
  const { status, reload, failed } = useComputerStatus(visible, 'system-permissions')

  if (!visible) return null

  const group: GroupDef = {
    id: 'system-permissions',
    label: t('sections.system-permissions'),
    unlabeled: true,
  }

  const rows: RowDef[] = [
    {
      id: 'full-disk-access',
      setting: 'system-permissions.full-disk-access',
      group,
      render: () => (
        <SystemPermissionControl
          kind="full-disk-access"
          state={status?.fullDiskAccess}
          failed={failed}
          remote={remote}
          onChanged={reload}
        />
      ),
    },
    {
      id: 'accessibility',
      setting: 'system-permissions.accessibility',
      group,
      render: () => (
        <SystemPermissionControl
          kind="accessibility"
          state={status?.accessibility}
          failed={failed}
          remote={remote}
          onChanged={reload}
        />
      ),
    },
    {
      id: 'screen-recording',
      setting: 'system-permissions.screen-recording',
      group,
      render: () => (
        <SystemPermissionControl
          kind="screen-recording"
          state={status?.screenRecording}
          failed={failed}
          remote={remote}
          onChanged={reload}
        />
      ),
    },
  ]

  return {
    id: 'system-permissions',
    title: t('sections.system-permissions'),
    description: t('pages.system-permissions', hostParams),
    icon: SquareLock02Icon,
    rows,
  }
}
