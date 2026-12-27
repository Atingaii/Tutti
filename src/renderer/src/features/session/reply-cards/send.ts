import { toast } from '@renderer/components/ui/toast'
import { hostAt, sessionHost } from '@renderer/lib/host'
import { sendErrorMessage, sendOnce } from '@renderer/lib/send-once'
import { rememberCard } from '@renderer/stores/reply-cards'
import { sendSessionMessage } from '../composer/session-handoff'

const sending = new Set<string>()

/**
 * Sends what the user pressed on a card as their message. The card folds to `shown` at once, and
 * opens again when the message did not go; it stays as it is when `shown` is null.
 */
export function sendFromCard(
  sessionId: string,
  key: string,
  text: string,
  shown: string | null,
): void {
  if (sending.has(key)) return
  sending.add(key)
  // An answer such as "/api" is words, not one of the agent's commands.
  const said = text.startsWith('/') ? ` ${text}` : text
  const hostId = sessionHost(sessionId)
  const content = [{ type: 'text' as const, text: said }]
  sendSessionMessage(sessionId, content, async () => {
    if (shown !== null) rememberCard(key, { sent: shown, open: false })
    await sendOnce({
      place: 'reply-card',
      hostId,
      scope: sessionId,
      sent: [key, said],
      send: (requestId) => hostAt(hostId, 'sessions.prompt', { sessionId, content, requestId }),
      onArrived: () => {
        if (shown !== null) rememberCard(key, { sent: shown })
      },
    })
    return true
  })
    .then((sent) => {
      if (sent && shown !== null) rememberCard(key, { sent: shown, open: false })
      if (!sent) rememberCard(key, { saving: undefined })
    })
    .catch((error: unknown) => {
      rememberCard(key, { saving: undefined, ...(shown !== null ? { sent: undefined } : {}) })
      toast(sendErrorMessage(error), undefined, { tone: 'warning' })
    })
    .finally(() => sending.delete(key))
}
