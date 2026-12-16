import { useEffect } from 'react'
import { Settings01Icon, UserIcon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { Icon, type AppShellProps } from '@renderer/components/affect/app-shell'
import { InsecureMark } from '@renderer/features/sidebar/insecure-card'
import { useCloudOff } from '@renderer/lib/cloud'
import { isHosted, isWeb, usesWorkspaceAccount } from '@renderer/lib/platform'
import { useFormattedShortcut } from '@renderer/lib/shortcuts'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import { useAccountStore } from '@renderer/stores/account'
import { useSettingsStore } from '@renderer/stores/settings'
import { setSettingsDot } from '@renderer/stores/updates'
import { openSettings, useViewStore } from '@renderer/stores/view'
import { AccountMenu } from './account-menu'
import { RemoteButton } from './remote-button'
import { identityOf } from './model'
import { PlanRing } from './plan-ring'
import { useSettingsAttention, useThisComputerName } from './use-account'

/**
 * The sidebar's account row for App Shell: who you are on one line, which opens the account menu,
 * then the plan ring, remote access and the Settings gear, each with its own click. The host this
 * window controls is the switcher's at the sidebar's top.
 */
export function useAccountShell(): Pick<
  AppShellProps,
  'user' | 'userMenu' | 'userAction' | 'userTools'
> {
  const { t } = useTranslation('sidebar')
  const identity = identityOf(useAccountStore((s) => s.status))
  const hidden = useSettingsStore((s) => s.settings.privacy.hideAccount)
  const self = useThisComputerName()
  const attention = useSettingsAttention()
  const cloudOff = useCloudOff()
  const settingsOpen = useViewStore((s) => s.settings.open)
  // Opening Settings is looking at what its dot pointed to.
  useEffect(() => {
    if (settingsOpen) setSettingsDot(false)
  }, [settingsOpen])

  // The standalone web client names its host. The workspace names the signed-in user.
  const plain = isWeb && !isHosted
  const email = useWorkspaceStore((s) => s.email)
  const displayName = useWorkspaceStore((s) => s.displayName)
  const avatar = useWorkspaceStore((s) => s.avatarUrl)

  const name = usesWorkspaceAccount
    ? hidden
      ? MASK
      : displayName || email || t('account.signedOut')
    : plain
      ? self
      : cloudOff
        ? t('account.selfHosted')
        : !identity.name
          ? t('account.signedOut')
          : hidden
            ? MASK
            : identity.name
  const person = plain || cloudOff || !identity.name || hidden
  const settingsShortcut = useFormattedShortcut('settings')

  return {
    user: {
      name,
      avatar: usesWorkspaceAccount
        ? hidden
          ? undefined
          : avatar
        : !person && identity.avatar
          ? identity.avatar
          : undefined,
      mark: (usesWorkspaceAccount ? hidden || !avatar : person) ? (
        <span className="ui-as-user__initials">
          <Icon icon={UserIcon} size={12} />
        </span>
      ) : undefined,
    },
    userMenu: (close) => <AccountMenu identity={identity} close={close} />,
    userAction: {
      icon: Settings01Icon,
      label: attention ? t('account.settingsAttention') : t('account.settings'),
      shortcut: settingsShortcut,
      onClick: () => openSettings(),
      dot: attention,
    },
    userTools: (
      <>
        <InsecureMark />
        <PlanRing />
        {!usesWorkspaceAccount && <RemoteButton />}
      </>
    ),
  }
}

// A hidden account's name, as the masked values elsewhere show it.
const MASK = '•'.repeat(8)
