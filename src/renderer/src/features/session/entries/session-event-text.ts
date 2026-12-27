import type { useTranslation } from 'react-i18next'
import { isKettuDividerEvent, type FromKettuEvent } from '@shared/thread'

type Translate = ReturnType<typeof useTranslation<'session'>>['t']

/** Match the visible event in a queue or a transcript without rendering the agent's prompt. */
export function sessionEventText(event: FromKettuEvent, t: Translate): string {
  if (isKettuDividerEvent(event)) {
    if (event.kind === 'file_access_reopened') return t('kettuEvent.fileAccessReopened')
    if (event.kind === 'file_access_allowed')
      return t('kettuEvent.fileAccessAllowed', { label: event.label })
    const prefix =
      event.kind === 'retried'
        ? t('kettuEvent.resumeDivider.prefix.retry')
        : event.reason === 'update'
          ? event.version
            ? t('kettuEvent.resumeDivider.prefix.update', { version: event.version })
            : t('kettuEvent.resumeDivider.prefix.updateBare')
          : event.reason === 'crash'
            ? t('kettuEvent.resumeDivider.prefix.crash')
            : t('kettuEvent.resumeDivider.prefix.restart')
    const suffix =
      event.kind === 'retried' || event.waiting === undefined
        ? t('kettuEvent.resumeDivider.suffix.default')
        : event.waiting === 'background'
          ? t('kettuEvent.resumeDivider.suffix.background')
          : t('kettuEvent.resumeDivider.suffix.user')
    return t('kettuEvent.resumeDivider.label', { prefix, suffix })
  }
  if (event.kind === 'resumed') return t(`kettuEvent.resumed.${event.reason}`)
  if (event.kind === 'work_asks') {
    return event.ask === 'plan'
      ? t('kettuEvent.workAsks.plan')
      : event.label
        ? t(`kettuEvent.workAsks.${event.ask}`, { label: event.label })
        : t(`kettuEvent.workAsks.${event.ask}Bare`)
  }
  if (event.kind === 'decision_answer') {
    if (event.answer === 'pick') {
      return event.note
        ? t('kettuEvent.decisionAnswer.pickWithNote', {
            label: event.optionLabel ?? event.optionId ?? '',
            note: event.note,
          })
        : t('kettuEvent.decisionAnswer.pick', {
            label: event.optionLabel ?? event.optionId ?? '',
          })
    }
    if (event.answer === 'revise') {
      return event.note
        ? t('kettuEvent.decisionAnswer.revise', { note: event.note })
        : t('kettuEvent.decisionAnswer.reviseBare')
    }
    return event.note
      ? t('kettuEvent.decisionAnswer.noneWithNote', { note: event.note })
      : t('kettuEvent.decisionAnswer.none')
  }
  if (event.kind === 'decision_undo') {
    return t('kettuEvent.decisionUndo')
  }
  if (event.label) {
    return event.note
      ? t('kettuEvent.inboxAnswer.withLabelAndNote', { label: event.label, note: event.note })
      : t('kettuEvent.inboxAnswer.withLabel', { label: event.label })
  }
  return event.note
    ? t('kettuEvent.inboxAnswer.withNote', { note: event.note })
    : t('kettuEvent.inboxAnswer.bare')
}
