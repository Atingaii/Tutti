import { useRef, useState } from 'react'
import { Attachment01Icon, Cancel01Icon } from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { WORKFLOW_STEP_ATTACHMENTS_FEATURE } from '@shared/remote/protocol'
import {
  MAX_STEP_INPUT_ATTACHMENTS,
  type StepInputAttachment,
  type TaskView,
} from '@shared/workflow'
import { Button } from '@renderer/components/ui/button'
import { Glyph } from '@renderer/features/shell/glyph'
import { taskHost } from '@renderer/lib/host'
import { useHostsStore } from '@renderer/stores/hosts'
import { useWebHostStore } from '@renderer/stores/web-host'
import { readStepAttachments, removeStepAttachment } from './step-attachments'

function canAttach(hostId: string | null): boolean {
  if (hostId === null && window.tutti.client !== 'web') return true
  const connection =
    hostId === null
      ? useWebHostStore.getState().host?.connection
      : useHostsStore.getState().status?.hosts?.find((h) => h.id === hostId)?.connection
  return (
    connection?.state === 'online' &&
    !!connection.features?.includes(WORKFLOW_STEP_ATTACHMENTS_FEATURE)
  )
}

/** Delay uploads until submit so dismissing a dialog never leaves a host draft behind. */
export function useStepFiles(taskId: string) {
  const { t } = useTranslation('tasks')
  const [files, setFiles] = useState<File[]>([])
  const [error, setError] = useState('')
  const input = useRef<HTMLInputElement>(null)
  const clear = () => {
    setFiles([])
    setError('')
  }
  const submit = async (
    send: (
      target: string | null,
      payload: { attachments?: StepInputAttachment[] },
    ) => Promise<TaskView>,
  ) => {
    const hostId = taskHost(taskId)
    if (!files.length) return send(hostId, {})
    if (!canAttach(hostId)) throw new Error(t('workbench.inputAttachUpdate'))
    const batch = await readStepAttachments(files, 0, { hostId })
    try {
      if (batch.errors.length) throw new Error(batch.errors[0])
      if (taskHost(taskId) !== hostId) throw new Error(t('workbench.inputAttachUpdate'))
      const result = await send(hostId, {
        attachments: batch.drafts.map(({ attachment }) => attachment),
      })
      clear()
      return result
    } catch (reason) {
      for (const draft of batch.drafts) void removeStepAttachment(draft, { hostId }).catch(() => {})
      throw reason
    }
  }
  const control = (busy: boolean) => (
    <div className="flex min-w-0 flex-wrap items-center gap-1">
      <input
        type="file"
        multiple
        hidden
        ref={input}
        onChange={(event) => {
          const selected = Array.from(event.currentTarget.files ?? [])
          event.currentTarget.value = ''
          if (files.length + selected.length > MAX_STEP_INPUT_ATTACHMENTS) {
            setError(t('workbench.inputAttachLimit', { limit: MAX_STEP_INPUT_ATTACHMENTS }))
            return
          }
          setError('')
          setFiles([...files, ...selected])
        }}
      />
      <Button
        type="button"
        variant="ghost"
        size="sm"
        disabled={busy || files.length >= MAX_STEP_INPUT_ATTACHMENTS}
        onClick={() => {
          if (!canAttach(taskHost(taskId))) {
            setError(t('workbench.inputAttachUpdate'))
            return
          }
          input.current?.click()
        }}
      >
        <Glyph icon={Attachment01Icon} size={14} />
        {t('workbench.inputAttach')}
      </Button>
      {files.map((file, index) => (
        <Button
          type="button"
          className="min-w-0 max-w-full"
          variant="outline"
          size="sm"
          disabled={busy}
          key={file.name + index}
          aria-label={t('workbench.inputAttachRemove', { name: file.name })}
          onClick={() => {
            setFiles(files.filter((_, i) => i !== index))
            setError('')
          }}
        >
          <span className="truncate">{file.name}</span>
          <Glyph icon={Cancel01Icon} size={12} />
        </Button>
      ))}
      {error && (
        <p role="alert" className="ks-card-error">
          {error}
        </p>
      )}
    </div>
  )
  return { control, clear, submit }
}
