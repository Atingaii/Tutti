import {
  BotIcon,
  LayoutLeftIcon,
  UserGroupIcon,
  Download04Icon,
  ComputerTerminal01Icon,
  HardDriveIcon,
  SquareLock02Icon,
  WorkflowSquare03Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { Icon } from '@renderer/components/affect/app-shell'
import { FleetUpdateCard } from '@renderer/features/updates/fleet-update-card'
import { useCloudOff } from '@renderer/lib/cloud'
import { useHostContext } from '@renderer/lib/host-features'
import {
  isWeb,
  isWorkspace,
  isWorkspaceDesktop,
  usesWorkspaceAccount,
} from '@renderer/lib/platform'
import { openSettings } from '@renderer/stores/view'
import { useHostsStore } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'
import type { SettingId } from '@shared/settings-catalog'
import { useAdvancedSection } from './advanced-section'
import { useComputerUseSection } from './computer-section'
import { useDevicesSection } from './devices-section'
import { useMemorySection } from './memory-section'
import { type GroupDef, type RowDef, type SectionDef } from './model'
import { useProjectConfigSection } from './project-config-section'
import { useProvidersSection } from './providers/providers-section'
import { AccountMemorySwitch } from './account-sections'
import { WorkspaceUpdates } from './workspace-updates'
import { ItemLine, ItemRow } from './rows'
import {
  useAboutSection,
  useAccountSection,
  useAgentsSection,
  useAppearanceSection,
  useArchivedSection,
  useArtifactsSection,
  useBrowserSection,
  useConversationSection,
  useGeneralSection,
  useGitSection,
  useHarnessesSection,
  useHostsSection,
  useNotificationsSection,
  useRemoteSection,
  useSharingSection,
  useTerminalSection,
  useUsageSection,
} from './section-defs'
import { useShortcutsSection } from './shortcuts-section'
import { useSshServersSection } from './ssh-servers/ssh-servers-section'
import { useSyncSection } from './sync-section-def'
import { useSystemPermissionsSection } from './system-permissions-section'

/** The rows with these ids, in this order. */
function take(section: SectionDef | null | undefined, ids: readonly string[]): RowDef[] {
  if (!section) return []
  return ids.flatMap((id) => section.rows.filter((row) => row.id === id))
}

/** The rows without these ids. */
function without(section: SectionDef | null | undefined, ids: readonly string[]): RowDef[] {
  return section ? section.rows.filter((row) => !ids.includes(row.id)) : []
}

function under(group: GroupDef, rows: RowDef[]): RowDef[] {
  return rows.map((row) => ({ ...row, group }))
}

/** The Updates group over the Computers list when paired remote computers exist. */
function fleetRow(hosts: SectionDef, hasRemoteHosts: boolean, label: string): RowDef[] {
  const setting = hosts.rows[0]?.setting
  if (isWeb || !hasRemoteHosts || !setting) return []
  return [
    {
      id: 'fleet-update',
      setting,
      unsearched: true,
      group: {
        id: 'fleet-update',
        label,
        card: () => <FleetUpdateCard />,
      },
      render: () => null,
    },
  ]
}

// Keep the original part id while visiting a subpage. Its subscriptions, the
// account-wide machine list and old deep links all use the same destination.
function link(part: SectionDef, setting: SettingId, group: GroupDef): RowDef {
  const open = () => openSettings(part.id)
  return {
    id: part.id,
    setting,
    item: { name: part.title, description: part.description },
    group,
    layout: 'custom',
    open,
    render: () => (
      <ItemRow
        item={part.id}
        label={part.title}
        tile={<Icon icon={part.icon} size={20} />}
        name={part.title}
        onOpen={open}
      >
        <ItemLine>{part.description}</ItemLine>
      </ItemRow>
    ),
  }
}

/**
 * The parts that belong to this client. Read outside the host the picker chose, so they always
 * show this computer's own.
 */
export function useClientParts() {
  const cloudOff = useCloudOff()
  const webHasConfigSync = useWebHostStore((s) => s.info?.configSync !== false)
  return {
    cloudOff,
    showSync: !isWeb || webHasConfigSync,
    general: useGeneralSection(),
    conversation: useConversationSection(),
    appearance: useAppearanceSection(),
    notifications: useNotificationsSection(),
    shortcuts: useShortcutsSection(),
    account: useAccountSection(),
    sync: useSyncSection(),
    browser: useBrowserSection(),
    hosts: useHostsSection(),
    devices: useDevicesSection(),
    about: useAboutSection(),
  }
}

export type ClientParts = ReturnType<typeof useClientParts>

/**
 * Settings' sections, in clusters: this client's, the host's, then About. Each section gathers
 * the parts that set one thing, so the rows of a former section keep their own hooks. Read under
 * the host the picker chose, as the host's parts are.
 */
export function useSettingsSections(client: ClientParts): SectionDef[][] {
  const { t } = useTranslation(['settings', 'updates'])
  const onHost = useHostContext()
  const hasRemoteHosts = useHostsStore((s) => (s.status?.hosts?.length ?? 0) > 0)
  const {
    cloudOff,
    showSync,
    general,
    conversation,
    appearance,
    notifications,
    shortcuts,
    account,
    sync,
    browser,
    hosts,
    devices,
    about,
  } = client
  const remote = useRemoteSection()
  const agents = useAgentsSection()
  const harnesses = useHarnessesSection()
  const providers = useProvidersSection()
  const memory = useMemorySection()
  const usage = useUsageSection()
  const git = useGitSection()
  const terminal = useTerminalSection()
  const sshServers = useSshServersSection()
  const computerUse = useComputerUseSection()
  const systemPermissions = useSystemPermissionsSection()
  const projectConfig = useProjectConfigSection()
  const archived = useArchivedSection()
  const artifacts = useArtifactsSection()
  const sharing = useSharingSection()
  const advanced = useAdvancedSection()

  const group = (id: string, label: string, extra?: Omit<GroupDef, 'id' | 'label'>): GroupDef => ({
    id,
    label,
    ...extra,
  })

  // ---- This client
  const generalPage: SectionDef = {
    ...general,
    rows: [
      ...under(group('language', t('general.groups.language')), take(general, ['language'])),
      ...under(
        // Keeps the note that remote access holds Tutti on in the background.
        {
          ...general.rows.find((r) => r.id === 'background')?.group,
          id: 'startup',
          label: t('general.groups.startup'),
        },
        take(general, [
          'open-at-login',
          'restore',
          'auto-resume-after-update',
          'background',
          'confirm-quit',
        ]),
      ),
    ],
  }

  const isLayout = (row: RowDef) => row.group?.id === 'sidebar' || row.group?.id === 'toolbar'
  const layoutPage: SectionDef = {
    id: 'layout',
    title: t('sections.layout'),
    description: t('pages.layout'),
    icon: LayoutLeftIcon,
    rows: [
      ...appearance.rows.filter((row) => row.group?.id === 'sidebar'),
      ...appearance.rows.filter((row) => row.group?.id === 'toolbar'),
    ],
  }
  const trayRow = take(general, ['tray-icon'])
  const trayStyle = appearance.rows.find((r) => r.id === 'tray-icon-style')
  const appearancePage: SectionDef = {
    ...appearance,
    rows: appearance.rows.flatMap((row) => {
      if (
        isLayout(row) ||
        ['conversation-width', 'code-block-wrap', 'code-block-expand'].includes(row.id)
      )
        return []
      if (row.id === 'tray-icon-style' && trayStyle?.group) {
        return [...under(trayStyle.group, trayRow), row]
      }
      return [row]
    }),
  }

  const display = group('display', t('conversation.groups.display'))
  const composer = conversation.rows.find((r) => r.id === 'restore-prompt-on-cancel')?.group
  const conversationPage: SectionDef = {
    ...conversation,
    rows: [
      ...(composer
        ? under(composer, [
            ...take(general, ['send-key', 'running-send']),
            ...take(conversation, ['restore-prompt-on-cancel', 'restore-attachments-on-cancel']),
            ...take(general, ['new-session-list']),
          ])
        : []),
      ...under(display, [
        ...take(general, [
          'thought-expand',
          'auto-expand-tools',
          'auto-expand-depth',
          'auto-collapse-after-turn',
          'outline-summaries',
        ]),
        ...take(conversation, ['reply-cards']),
        ...take(general, ['web-link-previews']),
        ...take(appearance, ['conversation-width', 'code-block-wrap', 'code-block-expand']),
      ]),
      ...take(conversation, [
        'board-placement',
        'auto-hide-floating-board',
        'new-session-board',
        'guided-questions',
      ]),
      ...under(group('prompt-cache', t('conversation.groups.promptCache')), [
        ...take(general, ['prompt-cache-drop-notice']),
        ...take(conversation, ['prompt-cache-expiry-notice']),
      ]),
    ],
  }

  const browserPage: SectionDef = { ...browser, rows: without(browser, ['proxy']) }
  const hostsPage = {
    ...hosts,
    rows: [...fleetRow(hosts, hasRemoteHosts, t('updates:fleet.groupTitle')), ...hosts.rows],
  }
  const accountPage = {
    ...account,
    rows: [...account.rows, ...take(general, ['cloud', 'other-connections'])],
  }
  const preferences = group('preferences', t('accountScope.preferences'))
  const syncPage: SectionDef = usesWorkspaceAccount
    ? {
        ...sync,
        title: t('sections.workspaceSync'),
        description: t('pages.accountData'),
        rows: [
          {
            id: 'memory-sync',
            setting: 'sync.domain-memory',
            item: { name: t('accountScope.memory'), description: t('accountScope.memoryDetail') },
            layout: 'custom',
            render: () => <AccountMemorySwitch />,
          },
          link(terminal, 'terminal.font-size', preferences),
          link(usage, 'usage.sidebar', preferences),
          link(artifacts, 'artifacts.document-project-files', preferences),
        ],
      }
    : sync

  // The account owns the relay and enrollment in a managed workspace. Keep the
  // host's transfer controls but never offer an unrelated pairing flow.
  const remotePage: SectionDef = isWorkspace
    ? {
        ...remote,
        description: t('pages.workspaceRemote'),
        rows: remote.rows.filter((row) => row.group?.id === 'tunnels' || row.group?.id === 'inbox'),
      }
    : remote

  const limits = group('limits', t('agents.groups.limits'))
  const started = agents.rows.find((r) => r.id === 'started-working')?.group
  const agentRows = agents.rows.filter(
    (r) =>
      !r.id.startsWith('workflow-') &&
      !r.id.startsWith('bots-') &&
      r.id !== 'user-roles' &&
      r.id !== 'strict-permissions' &&
      r.id !== 'agent-passwords' &&
      r.id !== 'continue-after-limit',
  )
  const agentsPage: SectionDef = {
    ...agents,
    rows: [
      ...agentRows.flatMap((row) =>
        row.id === 'started-unarchived' && started
          ? [row, ...under(started, take(conversation, ['auto-archive-finished-sessions']))]
          : [row],
      ),
      ...under(limits, [
        ...take(agents, ['continue-after-limit']),
        ...take(conversation, ['auto-switch-account-on-limit']),
      ]),
    ],
  }
  const rolesPage: SectionDef = {
    id: 'roles',
    title: t('sections.roles'),
    description: t('pages.roles', onHost),
    icon: UserGroupIcon,
    rows: under(
      group('roles', t('sections.roles'), { unlabeled: true }),
      take(agents, ['user-roles']),
    ),
  }

  const workflowsPage: SectionDef = {
    id: 'workflows',
    title: t('sections.workflows'),
    description: t('pages.workflows', onHost),
    icon: WorkflowSquare03Icon,
    rows: agents.rows.filter((r) => r.id.startsWith('workflow-')),
  }

  const botsPage: SectionDef = {
    id: 'bots',
    title: t('sections.bots'),
    description: t('pages.bots', onHost),
    icon: BotIcon,
    rows: [
      ...agents.rows.filter((r) => r.id.startsWith('bots-')),
      ...under(
        group('work', t('bots.groups.work')),
        take(conversation, ['auto-archive-finished-bot-work']),
      ),
    ],
  }

  const devtoolsPage: SectionDef = {
    ...git,
    id: 'devtools',
    title: t('sections.devtools'),
    description: t('pages.devtools', onHost),
    icon: ComputerTerminal01Icon,
    rows: [
      ...git.rows,
      link(terminal, 'terminal.shell', group('terminal', terminal.title, { unlabeled: true })),
    ],
  }
  const permissionGroup = group('access', t('sections.permissions'), { unlabeled: true })
  const permissionsPage: SectionDef = {
    id: 'permissions',
    title: t('sections.permissions'),
    description: t('pages.permissions', onHost),
    icon: SquareLock02Icon,
    rows: [
      ...under(permissionGroup, take(agents, ['strict-permissions', 'agent-passwords'])),
      link(projectConfig, 'project-config.permissions', permissionGroup),
      ...(systemPermissions
        ? [link(systemPermissions, 'system-permissions.full-disk-access', permissionGroup)]
        : []),
      link(computerUse, 'computer-use.enabled', permissionGroup),
      ...(!isWorkspaceDesktop ? [link(devices, 'devices.allowed-devices', permissionGroup)] : []),
    ],
  }

  const sessionsGroup = group('sessions', t('storage.groups.sessions'))
  const storagePage: SectionDef = {
    id: 'storage',
    title: t('sections.storage'),
    description: t('pages.storage', onHost),
    icon: HardDriveIcon,
    rows: [
      link(archived, 'storage.archived', sessionsGroup),
      ...under(sessionsGroup, take(advanced, ['scratch-root'])),
      ...take(advanced, ['storage']),
      ...under(
        group('space', t('storage.groups.space'), { unlabeled: true }),
        take(advanced, ['data-folder']),
      ),
      ...take(advanced, ['remove-sessions']),
    ],
  }
  const updatesPage: SectionDef = {
    id: 'updates',
    title: t('sections.updates'),
    description: t(usesWorkspaceAccount ? 'pages.workspaceUpdates' : 'pages.updates'),
    icon: Download04Icon,
    rows: [
      ...about.rows.filter(
        (row) => (row.group?.id === 'updates' && !isWorkspace) || row.group?.id === 'web',
      ),
      ...(usesWorkspaceAccount
        ? [
            {
              id: 'workspace-updates',
              setting: 'about.update' as const,
              item: { name: t('sections.hosts'), description: t('pages.workspaceUpdates') },
              layout: 'custom' as const,
              group: group('computers', t('sections.hosts')),
              render: () => <WorkspaceUpdates />,
            },
          ]
        : []),
    ],
  }
  const aboutPage = {
    ...about,
    rows: about.rows.filter((row) => row.group?.id !== 'updates' && row.group?.id !== 'web'),
  }

  const advancedPage: SectionDef = {
    ...advanced,
    rows: [
      ...take(advanced, ['proxy']),
      ...take(browser, ['proxy']).map((row) => ({
        here: true,
        ...row,
        id: 'browser-proxy',
        group: advanced.rows.find((r) => r.id === 'proxy')?.group,
      })),
      ...without(advanced, ['proxy', 'scratch-root', 'data-folder', 'storage', 'remove-sessions']),
    ],
  }

  return [
    [
      generalPage,
      appearancePage,
      layoutPage,
      conversationPage,
      notifications,
      shortcuts,
      browserPage,
      ...(!usesWorkspaceAccount && !cloudOff ? [accountPage] : []),
      ...(usesWorkspaceAccount || showSync ? [syncPage] : []),
      hostsPage,
    ],
    [
      agentsPage,
      harnesses,
      rolesPage,
      providers,
      memory,
      workflowsPage,
      botsPage,
      devtoolsPage,
      terminal,
      artifacts,
      sharing,
      ...(remotePage.rows.length ? [remotePage] : []),
      sshServers,
      permissionsPage,
      ...(systemPermissions ? [systemPermissions] : []),
      computerUse,
      projectConfig,
      devices,
      usage,
      storagePage,
      archived,
      advancedPage,
    ],
    [updatesPage, aboutPage],
  ]
}
