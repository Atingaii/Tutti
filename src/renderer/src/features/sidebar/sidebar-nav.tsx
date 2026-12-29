import { useMemo, type ReactElement, type ReactNode } from 'react'
import {
  Cancel01Icon,
  Home01Icon,
  MoreHorizontalIcon,
  PencilEdit02Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { useShallow } from 'zustand/react/shallow'
import { sidebarPagesForDisplay, type SidebarPage } from '@shared/settings'
import { isHiddenSidebarPageActive, partitionSidebarPages } from '@shared/sidebar-nav-hidden'
import { newSession, resolveCurrentNewSessionDraft } from '@renderer/app/actions'
import type { AppShellProps, ShellNavItem } from '@renderer/components/affect/app-shell'
import {
  ContextMenu,
  ContextMenuContent,
  ContextMenuItem,
  ContextMenuTrigger,
} from '@renderer/components/ui/context-menu'
import { useOverviewBadge } from '@renderer/features/overview/use-overview'
import { useRemoteDesktopAvailability } from '@renderer/features/remote-desktop/remote-desktop-availability'
import {
  runningRoutinesCount,
  strongestSignal,
  signalText,
} from '@renderer/features/routines/model'
import { useShownRoutines } from '@renderer/features/routines/window-routines'
import { useHasSessionDraft } from '@renderer/features/session/composer/drafts'
import { MenuGlyph } from '@renderer/features/shell/glyph'
import { formatShortcut } from '@renderer/lib/platform'
import { clearDailyBot, openDailyBot, useDailyBotShortcut } from '@renderer/stores/daily-bot'
import { useBotsStore } from '@renderer/stores/bots'
import { usePendingSession } from '@renderer/stores/pending-sessions'
import { useProjectsStore } from '@renderer/stores/projects'
import { useSessionsStore } from '@renderer/stores/sessions'
import { useSettingsStore } from '@renderer/stores/settings'
import { useViewStore } from '@renderer/stores/view'
import {
  NavDraftPill,
  NavShortcut,
  OverviewBadge,
  RemoteDesktopSignalMark,
  RoutineSignalMark,
  TightestLimit,
  TodayCost,
  TodayTokens,
} from './nav-ends'
import { HiddenPagesMenu, NavMenu } from './nav-menu'
import { availablePage, OPEN_PAGE, PAGE_ICON } from './sidebar-pages'

/**
 * The sidebar's menu for App Shell: New session, then the pages Settings shows, in its order, with
 * the row the main area shows marked, and at the rows' ends New session's shortcut, Overview's
 * count of what is for the user and the Routines and Usage rows' marks.
 */
export function useSidebarNav(): Pick<AppShellProps, 'nav' | 'active' | 'onNavigate'> {
  const { t } = useTranslation('sidebar')
  const { t: to } = useTranslation('overview')
  const { t: tu } = useTranslation('usage')
  const { t: trd } = useTranslation('remoteDesktop')
  const { t: tb } = useTranslation('bots')
  const dailyBot = useDailyBotShortcut()
  const dailyBotLabel = tb('dailyBot.title')
  const labels = {
    newSession: t('nav.newSession'),
    more: t('nav.more'),
    overview: t('nav.overview'),
    artifacts: t('nav.artifacts'),
    routines: t('nav.routines'),
    rooms: t('nav.rooms'),
    marketplace: t('nav.marketplace'),
    usage: tu('nav.usage'),
    remoteDesktop: trd('title'),
  }
  const roomSessions = useBotsStore(
    useShallow((s) =>
      Object.values(s.byId).flatMap(
        (bot) =>
          bot.chats?.flatMap((chat) =>
            chat.room && !chat.room.archived && !chat.archived && chat.sessionId
              ? [chat.sessionId]
              : [],
          ) ?? [],
      ),
    ),
  )
  const unreadRooms = useSessionsStore(
    (s) => roomSessions.filter((id) => s.byId[id]?.attention === 'unread').length,
  )
  const routines = useRoutinesRow()
  const usageEnd = useUsageEnd()
  const { waiting, unread } = useOverviewBadge()
  const badge = waiting || unread
  const attention = waiting
    ? to('badge.waiting', { count: waiting })
    : to('badge.unread', { count: unread })
  const remoteDesktop = useRemoteDesktopAvailability()
  const focusedPaneId = useViewStore((s) => s.layout.focus)
  const focusedPending = usePendingSession((s) => Boolean(s.byPane[focusedPaneId]))
  const current = useViewStore((s) => {
    if (s.settings.open) return null
    const main = s.main
    if (main.kind === 'new') return 'newSession'
    if (main.kind === 'overview') return 'overview'
    if (main.kind === 'artifacts' || (main.kind === 'artifact' && main.back.kind === 'artifacts'))
      return 'artifacts'
    if (main.kind === 'routines' || main.kind === 'routine') return 'routines'
    if (main.kind === 'marketplace') return 'marketplace'
    if (main.kind === 'rooms' || (main.kind === 'bot' && main.roomId)) return 'rooms'
    if (main.kind === 'usage') return 'usage'
    if (main.kind === 'remote-desktop-hub' || main.kind === 'remote-desktop') return 'remoteDesktop'
    return null
  })
  const routineRun = useRoutineRunShown()
  // 当聚焦 pane 正展示「正在启动会话」视图时，取消「新建会话」的高亮，提示可随时点击再开新会话。
  const resolvedCurrent = current === 'newSession' && focusedPending ? null : current
  const active = resolvedCurrent ?? (routineRun ? 'routines' : null)
  const { order: storedOrder, hidden } = useSettingsStore(
    useShallow((s) => ({
      order: s.settings.appearance.sidebarOrder,
      hidden: s.settings.appearance.sidebarHidden,
    })),
  )
  const order = sidebarPagesForDisplay(storedOrder)
  const ends: Record<SidebarPage, Partial<ShellNavItem>> = {
    overview: {
      end: badge ? <OverviewBadge count={badge} label={attention} /> : undefined,
      ariaLabel: badge ? `${labels.overview} · ${attention}` : undefined,
    },
    artifacts: {},
    routines: { end: routines.end, ariaLabel: routines.name },
    rooms: {
      end: unreadRooms ? (
        <OverviewBadge count={unreadRooms} label={to('badge.unread', { count: unreadRooms })} />
      ) : undefined,
    },
    marketplace: {},
    usage: { end: usageEnd },
    remoteDesktop: {
      end: (
        <RemoteDesktopSignalMark
          liveCount={remoteDesktop.liveCount}
          pausedCount={remoteDesktop.pausedCount}
          agentCount={remoteDesktop.agentCount}
        />
      ),
    },
  }
  const { visible: visiblePages, hidden: hiddenPages } = partitionSidebarPages(
    order.filter(availablePage),
    hidden,
    remoteDesktop.available ? [] : ['remoteDesktop'],
  )
  const activeSidebarPage: SidebarPage | null = active && active !== 'newSession' ? active : null
  const moreActive = isHiddenSidebarPageActive(activeSidebarPage, hiddenPages)
  const newSessionDraftKey = useCurrentNewSessionDraftKey()
  const hasNewSessionDraft = useHasSessionDraft(newSessionDraftKey)
  const newSessionTooltip = hasNewSessionDraft ? (
    <>
      <span>{t('row.draftTooltip')}</span>
      <span className="shrink-0 whitespace-pre opacity-60">{` ${formatShortcut('Mod+N')}`}</span>
    </>
  ) : undefined
  const nav: ShellNavItem[] = [
    {
      label: labels.newSession,
      icon: PencilEdit02Icon,
      end: hasNewSessionDraft ? (
        <NavDraftPill active={active === 'newSession'} />
      ) : (
        <NavShortcut keys="Mod+N" />
      ),
      ariaLabel: hasNewSessionDraft ? `${labels.newSession} — ${t('row.draftTooltip')}` : undefined,
      wrap: (row) => <NavMenu row={row} tooltip={newSessionTooltip} />,
    },
    ...(dailyBot
      ? [
          {
            label: dailyBotLabel,
            icon: Home01Icon,
            ariaLabel: dailyBot.name
              ? tb('dailyBot.openNamed', { name: dailyBot.name })
              : tb('dailyBot.open'),
            wrap: (row: ReactElement) => (
              <ContextMenu>
                <ContextMenuTrigger render={row} />
                <ContextMenuContent>
                  <ContextMenuItem onClick={() => clearDailyBot()}>
                    <MenuGlyph icon={Cancel01Icon} />
                    {tb('dailyBot.clear')}
                  </ContextMenuItem>
                </ContextMenuContent>
              </ContextMenu>
            ),
          },
        ]
      : []),
    ...visiblePages.map((page) => ({
      label: labels[page],
      icon: PAGE_ICON[page],
      ...ends[page],
      wrap: (row: ReactElement) => <NavMenu row={row} page={page} />,
    })),
    ...(hiddenPages.length > 0
      ? [
          {
            label: labels.more,
            icon: MoreHorizontalIcon,
            ariaLabel: t('nav.moreAria'),
            noNavigate: true,
            wrap: (row: ReactElement) => (
              <HiddenPagesMenu
                row={row}
                pages={hiddenPages}
                labels={labels}
                activePage={activeSidebarPage}
              />
            ),
          },
        ]
      : []),
  ]
  return {
    nav,
    active: moreActive ? labels.more : active ? labels[active] : undefined,
    onNavigate: (label) => {
      if (label === labels.newSession) return newSession()
      if (dailyBot && label === dailyBotLabel) return void openDailyBot()
      const page = order.find((p) => availablePage(p) && labels[p] === label)
      if (page) OPEN_PAGE[page]()
    },
  }
}

/** Reactive draft key matching `currentNewSessionDraft()` for the global New session nav row. */
function useCurrentNewSessionDraftKey(): string {
  const { main, newSessionDraft, projectPath } = useViewStore(
    useShallow((s) => ({
      main: s.main.kind === 'new' ? s.main : null,
      newSessionDraft: s.newSessionDraft,
      projectPath: s.projectPath,
    })),
  )
  const projects = useProjectsStore((s) => s.projects)
  return useMemo(
    () => resolveCurrentNewSessionDraft({ main, newSessionDraft, projectPath }, projects),
    [main, newSessionDraft, projectPath, projects],
  )
}

/** Whether the main area shows a session a routine ran, which the Routines row stands for. */
function useRoutineRunShown(): boolean {
  const id = useViewStore((s) =>
    s.main.kind === 'session' && !s.settings.open ? s.main.sessionId : null,
  )
  return useSessionsStore((s) => (id ? s.byId[id]?.origin === 'routine' : false))
}

/** 侧边栏「定时任务」导航行尾部标：聚合展示当前可见主机的运行态圆点/计数与最高优先级状态。 */
function useRoutinesRow(): { end: ReactNode; name: string | undefined } {
  const { t: tr } = useTranslation('routines')
  const routines = useShownRoutines()
  const signal = strongestSignal(routines)
  const runningCount = runningRoutinesCount(routines)
  if (!signal) return { end: undefined, name: undefined }
  const detail =
    runningCount > 0 && signal.kind !== 'running'
      ? tr('signal.withRunning', {
          signal: signalText(signal),
          running: tr('signal.running', { count: runningCount }),
        })
      : signalText(signal)
  return {
    end: <RoutineSignalMark signal={signal} runningCount={runningCount} />,
    name: tr('signal.name', { signal: detail }),
  }
}

/** The Usage row's end: today's tokens, cost or plan limit, as Settings chooses. */
function useUsageEnd(): ReactNode {
  const end = useSettingsStore((s) => s.settings.usage.sidebar)
  return end === 'today' ? (
    <TodayTokens />
  ) : end === 'cost' ? (
    <TodayCost />
  ) : end === 'limit' ? (
    <TightestLimit />
  ) : undefined
}
