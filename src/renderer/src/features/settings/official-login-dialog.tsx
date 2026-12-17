import { useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { AgentStatus, OfficialLogin, OfficialLoginMode } from '@shared/agent-host'
import { Input } from '@renderer/components/ui/input'
import { signInTerminal } from '@renderer/features/agents/sign-in-terminal'
import { Dialog, DialogClose } from '@renderer/components/ui/dialog'
import { isWeb } from '@renderer/lib/platform'
import { openSignInPage } from '@renderer/stores/agents'
import { useHostScope } from '@renderer/stores/host-scope'
import { useResolvedHostLabel } from '@renderer/stores/hosts'
import { LoadingDots, Segmented, SetButton, CommandLine } from './controls'
import {
  SettingsDialogBody,
  SettingsDialogContent,
  SettingsDialogFooter,
  SettingsDialogHeader,
  SettingsField,
} from './settings-dialog'

export function OfficialLoginDialog({
  status,
  onClose,
}: {
  status: AgentStatus
  onClose: () => void
}) {
  const { hostId } = useHostScope()
  const host = useResolvedHostLabel(hostId)
  const { t } = useTranslation(['settings', 'common'])
  const modes = status.officialLogin!
  const [mode, setMode] = useState<OfficialLoginMode>(() =>
    (hostId || isWeb) && modes.includes('codex-device') ? 'codex-device' : modes[0]!,
  )
  const [done, setDone] = useState(false)
  const [attempt, retry] = useState(0)
  return (
    <Dialog
      protected
      surface="sign-in"
      open
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
    >
      <SettingsDialogContent>
        <SettingsDialogHeader title={t('agents.official.title', { name: status.harnessName })}>
          {status.name}
          {host ? ' · ' + host : ''}
        </SettingsDialogHeader>
        <SettingsDialogBody>
          {!done && modes.length > 1 && (
            <Segmented<OfficialLoginMode>
              fullWidth
              label={t('agents.signInRow')}
              value={mode}
              options={modes.map((value) => ({
                value,
                label: t(`agents.official.${value}` as const),
              }))}
              onChange={setMode}
            />
          )}
          {done ? (
            <span role="status">{t('agents.official.done')}</span>
          ) : (
            <LoginStep
              key={mode + attempt}
              mode={mode}
              status={status}
              onRetry={() => retry((x) => x + 1)}
              onDone={() => setDone(true)}
            />
          )}
        </SettingsDialogBody>
        <SettingsDialogFooter>
          <DialogClose render={<SetButton size="md" variant="ghost" />}>
            {t(done ? 'common:actions.close' : 'common:actions.cancel')}
          </DialogClose>
        </SettingsDialogFooter>
      </SettingsDialogContent>
    </Dialog>
  )
}

function LoginStep({
  mode,
  status,
  onRetry,
  onDone,
}: {
  mode: OfficialLoginMode
  status: AgentStatus
  onRetry: () => void
  onDone: () => void
}) {
  const { request, hostId } = useHostScope()
  const { t } = useTranslation(['settings', 'common'])
  const agentId = status.id
  const [flow, setFlow] = useState<OfficialLogin | null>(null)
  const [error, setError] = useState<'failed' | 'invalid' | 'occupied' | 'existing' | null>(null)
  const [value, setValue] = useState('')
  const [submitting, setSubmitting] = useState(false)
  const locked = useRef(false)
  const finished = useRef(onDone)
  useEffect(() => {
    finished.current = onDone
  }, [onDone])
  const [copied, setCopied] = useState(false)
  useEffect(() => {
    let current = true
    let id: string | undefined
    let timer: ReturnType<typeof setTimeout>
    const cancel = () => {
      if (id)
        void request('agents.officialLogin', { agentId, action: 'cancel', id }).catch(() => {})
    }
    async function check() {
      if (!current) return
      if (!locked.current) {
        locked.current = true
        try {
          const next = await request(
            'agents.officialLogin',
            id ? { agentId, action: 'read', id } : { agentId, action: 'start', mode },
          )
          id = next.id
          if (!current) {
            cancel()
            return
          }
          setFlow(next)
          if (next.status === 'failed') {
            setError('failed')
            return
          }
          if (next.status === 'complete') {
            id = undefined
            finished.current()
            return
          }
        } catch (e) {
          const message = e instanceof Error ? e.message : ''
          if (current)
            setError(
              message.includes('port is in use')
                ? 'occupied'
                : message.includes('existing Codex')
                  ? 'existing'
                  : 'failed',
            )
          return
        } finally {
          locked.current = false
        }
      }
      if (current) timer = setTimeout(() => void check(), 1500)
    }
    timer = setTimeout(() => void check(), 0)
    return () => {
      current = false
      clearTimeout(timer)
      cancel()
    }
  }, [request, agentId, mode])
  const submit = async () => {
    if (!flow || locked.current || !value.trim()) return
    locked.current = true
    setSubmitting(true)
    setError(null)
    try {
      const next = await request('agents.officialLogin', {
        agentId,
        id: flow.id,
        action: 'submit',
        value: value.trim(),
      })
      if (next.status === 'complete') {
        onDone()
        return
      }
      setFlow(next)
      setValue('')
      if (next.status === 'failed') setError('failed')
    } catch {
      setError('invalid')
    } finally {
      locked.current = false
      setSubmitting(false)
    }
  }
  const command = status.authMethods.find(
    (m) =>
      m.type === 'terminal' &&
      m.command &&
      (mode === 'codex-browser'
        ? m.id === 'chat-gpt'
        : mode === 'codex-device'
          ? m.id === 'chat-gpt-device-code'
          : mode === 'claude-console'
            ? m.id === 'console-login'
            : true),
  )?.command
  if (error && error !== 'invalid')
    return (
      <>
        <p role="alert" className="tutti-sd__error">
          {t(`agents.official.${error}` as const)}
        </p>
        <div>
          <SetButton onClick={onRetry}>{t('common:actions.retry')}</SetButton>
        </div>
        {command && error === 'failed' && (
          <>
            {!mode.startsWith('codex-') && (
              <div>
                <SetButton onClick={() => signInTerminal(status, command, hostId)}>
                  {t('agents.official.terminal')}
                </SetButton>
              </div>
            )}
            <CommandLine command={command} />
          </>
        )}
      </>
    )
  const callback = mode === 'codex-browser'
  return (
    <>
      {flow?.url && (
        <>
          {flow.userCode && (
            <SettingsField label={t('agents.official.code')} hint={t('agents.official.codeHint')}>
              <div className="flex items-center justify-between gap-2">
                <strong className="k-mono select-all text-lg tracking-wider">
                  {flow.userCode}
                </strong>
                <SetButton
                  onClick={() =>
                    void navigator.clipboard.writeText(flow.userCode!).then(
                      () => setCopied(true),
                      () => setCopied(false),
                    )
                  }
                >
                  {t(copied ? 'agents.official.copied' : 'agents.official.copy')}
                </SetButton>
              </div>
            </SettingsField>
          )}
          <div className="flex flex-wrap items-center gap-2">
            <SetButton variant="primary" onClick={() => openSignInPage(flow.url!)}>
              {t('agents.official.open')}
            </SetButton>
            <span className="tutti-sd__hint">{new URL(flow.url).hostname}</span>
          </div>
          {!mode.endsWith('-device') && (
            <SettingsField
              label={t(callback ? 'agents.official.callback' : 'agents.official.paste')}
              htmlFor="official-result"
              hint={t(callback ? 'agents.official.callbackHint' : 'agents.official.pasteHint')}
            >
              <div className="flex items-center gap-2">
                <Input
                  type="password"
                  id="official-result"
                  className="min-w-0 flex-1"
                  placeholder={t(
                    callback ? 'agents.official.urlPlaceholder' : 'agents.official.codePlaceholder',
                  )}
                  aria-invalid={error === 'invalid'}
                  autoComplete="off"
                  spellCheck={false}
                  value={value}
                  onChange={(e) => {
                    setValue(e.target.value)
                    setError(null)
                  }}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' && !e.nativeEvent.isComposing) void submit()
                  }}
                />
                <SetButton
                  loading={submitting}
                  disabled={!value.trim() || submitting}
                  onClick={() => void submit()}
                >
                  {t('agents.official.submit')}
                </SetButton>
              </div>
              {error === 'invalid' && (
                <span role="alert" className="tutti-sd__error">
                  {t('agents.official.invalid')}
                </span>
              )}
            </SettingsField>
          )}
        </>
      )}
      <span role="status" className="flex items-center gap-2 text-secondary">
        <LoadingDots decorative className="size-3" />
        {t(
          !flow
            ? 'agents.official.start'
            : flow.status === 'verifying'
              ? 'agents.official.verifying'
              : 'agents.official.wait',
        )}
      </span>
    </>
  )
}
