import type { BotRequest } from '@shared/bots'
import { useBotsStore } from '@renderer/stores/bots'

export function useTaskWorkerOffline(request: BotRequest) {
  return useBotsStore(
    (s) =>
      request.targetHostId !== null &&
      s.targets.some((target) => target.hostId === request.targetHostId && !target.online),
  )
}
