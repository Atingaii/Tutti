import type { UserContent } from '@shared/thread'
import { i18n } from '@renderer/lib/i18n'
import { useAgentSwitchStore } from '@renderer/stores/agent-switch'

type SendHandoff = (content: UserContent[]) => Promise<boolean> | null

const senders = new WeakMap<HTMLElement, SendHandoff>()

export function findSessionComposer(sessionId: string, within: ParentNode = document) {
  return Array.from(
    within.querySelectorAll<HTMLElement>(`[data-composer-session="${CSS.escape(sessionId)}"]`),
  ).find((element) => element.checkVisibility({ visibilityProperty: true }))
}

export function registerHandoffSender(element: HTMLElement, send: SendHandoff): () => void {
  senders.set(element, send)
  return () => {
    senders.delete(element)
  }
}

export async function sendSessionMessage(
  sessionId: string,
  content: UserContent[],
  sendNormally: () => Promise<boolean>,
): Promise<boolean> {
  const composer = findSessionComposer(sessionId)
  const send = composer && senders.get(composer)
  const handoff = send?.(content)
  if (handoff) return handoff
  const { pending, providers } = useAgentSwitchStore.getState()
  if (pending[sessionId] || providers[sessionId]) {
    throw new Error(i18n.t('composer:switchAgent.betweenTurns'))
  }
  return sendNormally()
}
