import { create } from 'zustand'
import type { AccountStatus } from '@shared/account'
import { botDefaultChat, isBotDefaultCandidate, type BotView } from '@shared/bots'
import { isHostOnline } from '@shared/remote/hosts'
import { toast } from '@renderer/components/ui/toast'
import { botHost, learnSessionHosts } from '@renderer/lib/host'
import { hostConnections } from '@renderer/lib/host-connections'
import { i18n } from '@renderer/lib/i18n'
import { isWeb, usesWorkspaceAccount } from '@renderer/lib/platform'
import { readJson } from '@renderer/lib/storage'
import { useAccountStore } from './account'
import { useProfile } from './account-preferences'
import { closeBotDiffPreview, closeBotMemoryDoc, setBotRecord, useBotPanelStore } from './bot-panel'
import { normalizeBotView, useBotsStore } from './bots'
import { useConnectionStore } from './connection'
import { otherHosts, useHostsStore } from './hosts'
import { openBot, useViewStore } from './view'
import { useWebHostStore, type WebHost } from './web-host'
import { useWorkspaceStore } from './workspace'

interface DailyBotTarget {
  homeHostId: string | null
  botId: string
}

const storagePrefix = 'tutti.dailyBot.'
const desktopKey = storagePrefix + 'desktop'
const useDailyBotStore = create(() => ({ revision: 0 }))

function storageKey(
  account: string | undefined,
  desktop: AccountStatus | null,
  webHost: WebHost | null,
  desktopLocal: boolean,
): string | null {
  if (usesWorkspaceAccount) {
    if (!isWeb && !account && desktopLocal) return desktopKey
    if (
      !account ||
      (isWeb && (webHost?.account !== account || webHost.connection.state === 'stopped'))
    ) {
      return null
    }
    return storagePrefix + JSON.stringify(['account', account])
  }
  if (isWeb) {
    if (!webHost?.device.id || webHost.connection.state === 'stopped') return null
    return (
      storagePrefix + JSON.stringify(['pairing', webHost.id, webHost.device.id, webHost.account])
    )
  }
  if (desktop?.state === 'signed-in') {
    return storagePrefix + JSON.stringify(['account', desktop.account.id])
  }
  return desktop?.state === 'signed-out' && desktop.reason === null ? storagePrefix + 'local' : null
}

function currentKey(): string | null {
  return storageKey(
    useProfile.getState().profile?.account,
    useAccountStore.getState().status,
    useWebHostStore.getState().host,
    useWorkspaceStore.getState().desktopLocal,
  )
}

function selection(key: string | null): DailyBotTarget | null {
  if (!key) return null
  const value = readJson<Partial<DailyBotTarget> | null>(key, null)
  if (
    !value ||
    (key === desktopKey && value.homeHostId !== null) ||
    typeof value.botId !== 'string' ||
    value.botId.length === 0 ||
    (value.homeHostId !== null &&
      (typeof value.homeHostId !== 'string' || value.homeHostId.length === 0))
  ) {
    return null
  }
  return { homeHostId: value.homeHostId, botId: value.botId }
}

function updateSelection(key: string, next: DailyBotTarget | null): boolean {
  try {
    if (next) localStorage.setItem(key, JSON.stringify(next))
    else localStorage.removeItem(key)
  } catch {
    return false
  }
  useDailyBotStore.setState((s) => ({ revision: s.revision + 1 }))
  return true
}

window.addEventListener('storage', (event) => {
  if (event.key === null || event.key === currentKey()) {
    useDailyBotStore.setState((s) => ({ revision: s.revision + 1 }))
  }
})

function useDailyBotIdentity() {
  const account = useProfile((s) => s.profile?.account)
  const desktop = useAccountStore((s) => s.status)
  const webHost = useWebHostStore((s) => s.host)
  const self = useHostsStore((s) => s.status?.self.hostId)
  useDailyBotStore((s) => s.revision)
  const desktopLocal = useWorkspaceStore((s) => s.desktopLocal)
  const key = storageKey(account, desktop, webHost, desktopLocal)
  return { key, target: selection(key), primary: usesWorkspaceAccount ? self : webHost?.id }
}

function sameTarget(target: DailyBotTarget | null, other: DailyBotTarget): boolean {
  return target?.homeHostId === other.homeHostId && target.botId === other.botId
}

function homeOf(route: string | null, primary: string | undefined): string | null | undefined {
  return route === null && isWeb ? primary : route
}

function primaryId(webHost: WebHost | null): string | undefined {
  return usesWorkspaceAccount ? useHostsStore.getState().status?.self.hostId : webHost?.id
}

function routeTo(target: DailyBotTarget): string | null | undefined {
  const webHost = useWebHostStore.getState().host
  if (isWeb && webHost && target.homeHostId === primaryId(webHost)) {
    return isHostOnline(webHost.connection) ? null : undefined
  }
  if (target.homeHostId === null) {
    return !isWeb && useConnectionStore.getState().agentHost === 'connected' ? null : undefined
  }
  const host = otherHosts(useHostsStore.getState()).find((item) => item.id === target.homeHostId)
  return isHostOnline(host?.connection) ? target.homeHostId : undefined
}

function personalMain(bot: BotView) {
  const chat = botDefaultChat(bot)
  if (!chat || chat.sessionId !== bot.mainSessionId) return null
  if (bot.defaultChatId ? chat.id !== bot.defaultChatId : !chat.sessionId && chat.kind !== 'main') {
    return null
  }
  if (
    chat.sessionId &&
    bot.chats?.some((item) => item.sessionId === chat.sessionId && !isBotDefaultCandidate(item))
  ) {
    return null
  }
  return chat
}

export function useDailyBotMenuAction(bot: BotView, home: string | null): 'set' | 'clear' | null {
  const { key, target, primary } = useDailyBotIdentity()
  const homeHostId = homeOf(home, primary)
  if (!key || homeHostId === undefined || (key === desktopKey && homeHostId !== null)) return null
  if (sameTarget(target, { homeHostId, botId: bot.id })) return 'clear'
  return personalMain(bot) ? 'set' : null
}

export function setDailyBot(botId: string, home: string | null): void {
  const key = currentKey()
  const homeHostId = homeOf(home, primaryId(useWebHostStore.getState().host))
  if (!key || homeHostId === undefined || (key === desktopKey && homeHostId !== null)) return
  const target = { homeHostId, botId }
  const { byId, homes } = useBotsStore.getState()
  const bot = byId[botId]
  if (!bot || homes[botId] !== home || routeTo(target) !== home || !personalMain(bot)) return
  if (updateSelection(key, target)) toast(i18n.t('bots:dailyBot.saved', { name: bot.name }))
  else toast(i18n.t('bots:dailyBot.saveFailed'), undefined, { tone: 'warning' })
}

export function clearDailyBot(bot?: { id: string; home: string | null }): void {
  const key = currentKey()
  if (bot) {
    const homeHostId = homeOf(bot.home, primaryId(useWebHostStore.getState().host))
    if (homeHostId === undefined || !sameTarget(selection(key), { homeHostId, botId: bot.id }))
      return
  }
  if (key && !updateSelection(key, null)) {
    toast(i18n.t('bots:dailyBot.saveFailed'), undefined, { tone: 'warning' })
  }
}

export function useDailyBotId(): string | null {
  const { target, primary } = useDailyBotIdentity()
  return useBotsStore((s) => {
    if (!target) return null
    const route = s.homes[target.botId]
    return route !== undefined && homeOf(route, primary) === target.homeHostId ? target.botId : null
  })
}

export function useDailyBotShortcut(): { name: string | undefined } | null {
  const { target, primary } = useDailyBotIdentity()
  const name = useBotsStore((s) => {
    if (!target) return undefined
    const home = s.homes[target.botId]
    return home !== undefined && homeOf(home, primary) === target.homeHostId
      ? s.byId[target.botId]?.name
      : undefined
  })
  return target ? { name } : null
}

let openRequest = 0

export async function openDailyBot(): Promise<void> {
  const request = ++openRequest
  const key = currentKey()
  const target = selection(key)
  if (!target) return
  const { botId } = target
  const home = routeTo(target)
  const unavailable = (reason: 'offline' | 'unavailable') =>
    toast(i18n.t(`bots:dailyBot.${reason}`), undefined, { tone: 'warning' })
  if (home === undefined) {
    unavailable('offline')
    return
  }
  const before = useBotsStore.getState()
  if (before.byId[botId] && before.homes[botId] !== home) {
    unavailable('unavailable')
    return
  }
  const view = useViewStore.getState().main
  // Read the current main without learning a routing entry until its Home Host is verified.
  const params = { botId }
  const reply = await (
    home === null
      ? window.tutti.agents.request('bots.get', params)
      : (hostConnections().request(home, 'bots.get', params) as Promise<BotView>)
  ).catch(() => null)
  if (
    request !== openRequest ||
    key !== currentKey() ||
    !sameTarget(selection(key), target) ||
    view !== useViewStore.getState().main
  ) {
    return
  }
  if (routeTo(target) !== home) {
    unavailable('offline')
    return
  }
  const current = useBotsStore.getState()
  const live = current.byId[botId]
  if (
    reply?.id !== botId ||
    (live && current.homes[botId] !== home) ||
    (before.byId[botId] && !live)
  ) {
    unavailable('unavailable')
    return
  }
  const bot = live && live !== before.byId[botId] ? live : normalizeBotView(reply)
  const chat = personalMain(bot)
  if (!chat) {
    unavailable('unavailable')
    return
  }
  if (bot !== live) current.receiveBot(bot, home)
  if (useBotsStore.getState().homes[botId] !== home || botHost(botId) !== home) {
    unavailable('unavailable')
    return
  }
  if (home !== null && chat.sessionId) learnSessionHosts(home, [chat.sessionId])
  if (useBotPanelStore.getState().memoryDoc?.botId === botId) closeBotMemoryDoc()
  setBotRecord(botId, false)
  closeBotDiffPreview(botId)
  current.showChat(botId, chat.id)
  openBot(botId)
}
