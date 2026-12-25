import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { parseBotRequirements, type BotAcceptance } from '@shared/bot-review'
import { Button } from '@renderer/components/ui/button'
import { Checkbox } from '@renderer/components/ui/checkbox'
import { Input } from '@renderer/components/ui/input'
import { Textarea } from '@renderer/components/ui/textarea'
import { errorMessage } from '@renderer/lib/host'
import { useBotsStore } from '@renderer/stores/bots'

export function RequirementsEditor({
  botId,
  requestId,
  acceptance,
}: {
  botId: string
  requestId: string
  acceptance: BotAcceptance
}) {
  const { t } = useTranslation('bots')
  const reviewWork = useBotsStore((s) => s.reviewWork)
  const [editing, setEditing] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [constraints, setConstraints] = useState('')
  const [rows, setRows] = useState<
    { id: string; text: string; evidence: string; required: boolean }[]
  >([])
  function edit() {
    setConstraints(acceptance.constraints.join('\n'))
    setRows(acceptance.criteria)
    setError('')
    setEditing(true)
  }
  function change(id: string, patch: Partial<(typeof rows)[number]>) {
    setRows(rows.map((row) => (row.id === id ? { ...row, ...patch } : row)))
  }
  async function save() {
    const requirements = parseBotRequirements({
      constraints: constraints
        .split('\n')
        .map((line) => line.trim())
        .filter(Boolean),
      done_when: rows.map(({ text, evidence, required }) => ({ text, evidence, required })),
      message_id: acceptance.messageId,
      user_words: acceptance.summary,
    })
    if (!requirements) {
      setError(t('requirements.invalid'))
      return
    }
    setBusy(true)
    setError('')
    try {
      await reviewWork(botId, {
        kind: 'revise',
        requestId,
        revision: acceptance.revision,
        acceptance: requirements,
      })
      setEditing(false)
    } catch (cause) {
      setError(errorMessage(cause))
    } finally {
      setBusy(false)
    }
  }
  if (!editing)
    return (
      <Button size="xs" variant="ghost" className="w-fit" onClick={edit}>
        {t('requirements.title')}
      </Button>
    )
  return (
    <fieldset disabled={busy} className="grid min-w-0 gap-2 rounded-md bg-subtle p-2">
      <label className="grid gap-1">
        {t('requirements.constraints')}
        <Textarea value={constraints} onChange={(event) => setConstraints(event.target.value)} />
      </label>
      {rows.map((row) => (
        <div key={row.id} className="grid gap-1 border-t border-subtle pt-2">
          <Input
            maxLength={512}
            aria-label={t('requirements.text')}
            placeholder={t('requirements.text')}
            value={row.text}
            onChange={(event) => change(row.id, { text: event.target.value })}
          />
          <Input
            maxLength={512}
            aria-label={t('requirements.evidence')}
            placeholder={t('requirements.evidence')}
            value={row.evidence}
            onChange={(event) => change(row.id, { evidence: event.target.value })}
          />
          <div className="flex flex-wrap items-center justify-between gap-1">
            <label className="flex items-center gap-1">
              <Checkbox
                checked={row.required}
                onCheckedChange={(required) => change(row.id, { required })}
              />
              {t('requirements.required')}
            </label>
            <Button
              size="xs"
              variant="ghost"
              disabled={rows.length === 1}
              onClick={() => setRows(rows.filter((other) => row.id !== other.id))}
            >
              {t('requirements.remove')}
            </Button>
          </div>
        </div>
      ))}
      <Button
        size="xs"
        variant="outline"
        disabled={rows.length >= 16}
        onClick={() =>
          setRows([...rows, { id: crypto.randomUUID(), text: '', evidence: '', required: true }])
        }
      >
        {t('requirements.add')}
      </Button>
      <p className="text-caption text-secondary">{t('requirements.hint')}</p>
      {error && (
        <p role="alert" className="text-danger">
          {error}
        </p>
      )}
      <div className="flex flex-wrap gap-1">
        <Button size="xs" onClick={() => void save()}>
          {t('requirements.save')}
        </Button>
        <Button size="xs" variant="ghost" onClick={() => setEditing(false)}>
          {t('work.cancel')}
        </Button>
      </div>
    </fieldset>
  )
}
