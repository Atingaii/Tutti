import { useTranslation } from 'react-i18next'
import type { ReportMode, RoutineFollowUp, Schedule } from '@shared/routines'

export function FollowUpDetails({
  binding,
  schedule,
  reportMode,
  showPurpose = false,
}: {
  binding: RoutineFollowUp
  schedule: Schedule
  reportMode?: ReportMode
  showPurpose?: boolean
}) {
  const { t, i18n } = useTranslation('routines')
  const timeZone = schedule.kind === 'every' ? undefined : schedule.timeZone
  const expiry =
    binding.expiresAt === null
      ? null
      : new Intl.DateTimeFormat(i18n.language, {
          dateStyle: 'medium',
          timeStyle: 'short',
          ...(timeZone ? { timeZone } : {}),
        }).format(binding.expiresAt)
  const check =
    binding.check.kind === 'file'
      ? `${t('followUp.fileCheck')} · ${binding.check.path}`
      : t(binding.check.kind === 'item' ? 'followUp.itemCheck' : 'followUp.agentCheck')
  return (
    <dl className="grid min-w-0 grid-cols-[auto_minmax(0,1fr)] gap-x-4 gap-y-2 p-3 text-small">
      <dt>{t('followUp.title')}</dt>
      <dd>{t(`followUp.${binding.kind}`)}</dd>
      <dt>{t('followUp.bot')}</dt>
      <dd className="break-words">{binding.botName}</dd>
      <dt>{t('followUp.item')}</dt>
      <dd className="break-words">{binding.itemTitle}</dd>
      <dt>{t('followUp.workspace')}</dt>
      <dd className="break-words">{binding.projectPath ?? t('followUp.botWorkspace')}</dd>
      <dt>{t('followUp.check')}</dt>
      <dd className="break-words">
        {check}
        <p className="mt-1 text-secondary">
          {t(binding.check.kind === 'agent' ? 'followUp.agentAccess' : 'followUp.readOnly')}
        </p>
      </dd>
      {timeZone && (
        <>
          <dt>{t('followUp.zone')}</dt>
          <dd>{timeZone}</dd>
        </>
      )}
      {expiry && (
        <>
          <dt>{t('followUp.expires')}</dt>
          <dd>{expiry}</dd>
        </>
      )}
      {reportMode && (
        <>
          <dt>{t('followUp.report')}</dt>
          <dd>{t(`followUp.${reportMode}`)}</dd>
        </>
      )}
      <dt>{t('followUp.source')}</dt>
      <dd className="max-h-44 overflow-auto whitespace-pre-wrap break-words select-text" dir="auto">
        {binding.ownerQuote}
      </dd>
      {showPurpose && (
        <>
          <dt>{t('followUp.purpose')}</dt>
          <dd
            className="max-h-44 overflow-auto whitespace-pre-wrap break-words select-text"
            dir="auto"
          >
            {binding.purpose}
          </dd>
        </>
      )}
    </dl>
  )
}
