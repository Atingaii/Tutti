import { createContext, useContext, useRef, useState } from 'react'
import type { SettingsPatch } from '@shared/settings'
import type { AgentId } from '@shared/thread'
import { errorMessage } from '@renderer/lib/host'
import { useHostScope } from '@renderer/stores/host-scope'

interface ModelInput {
  model: string
  effort: string
}

type Form = 'pin' | 'add'

function useModelInputs() {
  const [inputs, setInputs] = useState<Partial<Record<AgentId, ModelInput>>>({})
  return (id: AgentId | null) => {
    const draft = id ? inputs[id] : undefined
    return {
      model: draft?.model ?? '',
      effort: draft?.effort ?? '',
      edit(patch: Partial<ModelInput>) {
        if (!id) return
        setInputs((current) => ({
          ...current,
          [id]: { model: '', effort: '', ...current[id], ...patch },
        }))
      },
      clearIfUnchanged() {
        if (!id) return
        setInputs((current) => {
          if (current[id] !== draft) return current
          const next = { ...current }
          delete next[id]
          return next
        })
      },
    }
  }
}

// This scope is keyed by computer and section. Only a confirmed save clears the
// submitted draft. Neither a delayed reply nor a reconnect consumes newer edits.
export function useDraftState() {
  const { useSettingsStore } = useHostScope()
  const [selectedAgent, setSelectedAgent] = useState<AgentId | ''>('')
  const pins = useModelInputs()
  const additions = useModelInputs()
  const [pending, setPending] = useState(false)
  const [failure, setFailure] = useState<{ form: Form; message: string } | null>(null)
  const writing = useRef(false)

  const submit = async (form: Form, patch: SettingsPatch, saved: () => void) => {
    if (writing.current) return
    writing.current = true
    setPending(true)
    setFailure(null)
    try {
      await useSettingsStore.getState().update(patch)
      saved()
    } catch (error) {
      setFailure({ form, message: errorMessage(error) })
    } finally {
      writing.current = false
      setPending(false)
    }
  }
  return { selectedAgent, setSelectedAgent, pins, additions, pending, failure, submit }
}

export const WorkflowModelDraft = createContext<ReturnType<typeof useDraftState> | null>(null)

export function useWorkflowModelDraft() {
  const fallback = useDraftState()
  return useContext(WorkflowModelDraft) ?? fallback
}
