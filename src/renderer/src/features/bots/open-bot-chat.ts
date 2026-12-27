import type { SessionSummary } from '@shared/agent-host'
import { botChatOfSession, botChats } from '@shared/bots'
import { emitAppEvent } from '@renderer/app/events'
import { backTo } from '@renderer/app/history'
import { useBotsStore } from '@renderer/stores/bots'
import { revealMessage } from '@renderer/stores/reveal'
import { hostOfSession } from '@renderer/stores/sessions'
import { openBot, openSession } from '@renderer/stores/view'

/** Family navigation keeps a Bot root in the exact chat or Room that owns it. */
export function openSessionHome(session: SessionSummary, back = false): void {
  const botId = session.bot?.botId
  if (botId && session.origin === 'bot_main' && session.archivedAt === null) {
    const { byId, homes } = useBotsStore.getState()
    const bot = byId[botId]
    const chat = bot && botChatOfSession(bot, session.id)
    if (chat && !chat.archived && (homes[botId] ?? null) === hostOfSession(session)) {
      openBotChat(botId, session.id, null, { back })
      return
    }
  }
  const open = () => openSession(session.id, session.projectPath)
  if (back) backTo({ kind: 'session', sessionId: session.id }, open)
  else open()
}

/** Selects the unarchived chat owning `sessionId` inside `botId` when present. */
export function selectBotChatSession(botId: string, sessionId: string | null): void {
  const state = useBotsStore.getState()
  const bot = state.byId[botId]
  if (!bot) return
  const chat = botChatOfSession(bot, sessionId)
  const shown = chat && !chat.archived ? chat : null
  state.showChat(botId, (shown ?? botChats(bot)[0]!).id)
}

/**
 * 打开指定 Bot 页面并切换到 `sessionId` 对应的对话（若不存在或已归档则回落到默认对话）；
 * 传入 `entryId` 时同步登记定位目标并在下一帧触发滚动高亮，兼容页面懒加载或刚挂载场景。
 */
export function openBotChat(
  botId: string,
  sessionId: string | null,
  entryId: string | null = null,
  options?: { replace?: boolean; back?: boolean },
): void {
  const state = useBotsStore.getState()
  const bot = state.byId[botId]
  const chat = bot ? botChatOfSession(bot, sessionId) : null
  const shown = chat && !chat.archived ? chat : null
  if (!shown?.room) selectBotChatSession(botId, sessionId)
  const roomId = shown?.room ? shown.id : undefined
  const open = () => openBot(botId, { roomId, replace: options?.replace })
  if (options?.back) backTo({ kind: 'bot', botId, roomId }, open)
  else open()
  const target = shown?.sessionId ?? bot?.mainSessionId ?? sessionId ?? null
  if (target && entryId) {
    revealMessage({ sessionId: target, entryId, pos: null })
    requestAnimationFrame(() => emitAppEvent({ kind: 'reveal-entry', sessionId: target, entryId }))
  }
}
