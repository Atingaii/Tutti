// React hook and live-snapshot helper resolving a Bot's true owning host and memory access state.

import { useMemo } from 'react'
import { isHostOnline } from '@shared/remote/hosts'
import { isWeb } from '@renderer/lib/platform'
import { useWebHostStore } from '@renderer/stores/web-host'
import {
  resolveBotHomeHostId,
  resolveBotMemoryAccess,
  type BotMemoryAccess,
} from '@shared/bot-memory-access'
import { botHost } from '@renderer/lib/host'
import { useBotsStore, type BotMemoryAccessOptions } from '@renderer/stores/bots'
import { useOtherHost } from '@renderer/stores/hosts'

export { readBotMemoryAccess } from '@renderer/stores/bots'

/**
 * Reactively resolves a Bot's true owning host and memory read/mutation eligibility, distinguishing
 * local Bots, online remote Bots, offline remote Bots, and offline synced-backup Bot views.
 */
export function useBotMemoryAccess(
  botId: string,
  options?: BotMemoryAccessOptions,
): BotMemoryAccess {
  const isLiveBot = useBotsStore((s) => Boolean(s.byId[botId]))
  const mappedHome = useBotsStore((s) =>
    s.homes && Object.hasOwn(s.homes, botId) ? (s.homes[botId] ?? null) : undefined,
  )
  const learnedHostId = botHost(botId)
  const homeHostId = useMemo(
    () =>
      resolveBotHomeHostId({
        botId,
        homes: mappedHome === undefined ? undefined : { [botId]: mappedHome },
        learnedHostId,
      }),
    [botId, mappedHome, learnedHostId],
  )
  const remoteHost = useOtherHost(homeHostId)
  const remoteHostConnection = remoteHost?.connection ?? null
  const primaryOffline = useWebHostStore(
    (s) => homeHostId === null && isWeb && !isHostOnline(s.host?.connection),
  )
  const offlineHint = primaryOffline || !!options?.offlineHint
  return useMemo(
    () =>
      resolveBotMemoryAccess({
        botId,
        homes: mappedHome === undefined ? undefined : { [botId]: mappedHome },
        learnedHostId,
        isLiveBot,
        remoteHostConnection,
        offlineHint,
      }),
    [botId, mappedHome, learnedHostId, isLiveBot, remoteHostConnection, offlineHint],
  )
}
