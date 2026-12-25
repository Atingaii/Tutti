import { createContext, useContext, useState } from 'react'
import type { AgentId } from '@shared/thread'

export function useDraftState() {
  const [selectedAgent, setSelectedAgent] = useState<AgentId | ''>('')
  const [draft, setDraft] = useState<{ text: string; pickedScope: string | null }>({
    text: '',
    pickedScope: null,
  })
  return { selectedAgent, setSelectedAgent, draft, setDraft }
}

export const WorkflowModelDraft = createContext<ReturnType<typeof useDraftState> | null>(null)

export function useWorkflowModelDraft() {
  const fallback = useDraftState()
  return useContext(WorkflowModelDraft) ?? fallback
}
