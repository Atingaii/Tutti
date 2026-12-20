// 无损三视图（画布 | 分屏 | YAML）DAG 工作流编排器。
// 原始 YAML 文本为唯一真实来源；表单与顶栏读取即时解析视图（避免 IME 输入跳标与吞字），
// 仅对重型 DAG 画布做延迟渲染；顶栏基于 `@container/top-bar` 渐进降级确保全宽度零撞车。

import type { StepPick, WorkflowExecution } from '@shared/workflow'
import { useWorkspaceStore } from '@renderer/stores/workspace'
import { hostScope, LOCAL_SCOPE } from '@renderer/stores/host-scope'
import { changeWorkflowSettings } from '@renderer/features/settings/workflow-data'
import { ExecutionOptions } from './execution-options'
import { WorkflowStepInspector } from '@renderer/features/session/new-session/workflow-step-inspector'
import {
  useCallback,
  useDeferredValue,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from 'react'
import {
  Alert02Icon,
  ArrowLeft02Icon,
  ArrowUp02Icon,
  CodeIcon,
  Copy01Icon,
  FlowIcon,
  MoreHorizontalIcon,
  PlayIcon,
  Settings02Icon,
  Shield01Icon,
  SidebarRightIcon,
  SparklesIcon,
  Tick02Icon,
} from '@hugeicons/core-free-icons'
import { useTranslation } from 'react-i18next'
import { useDefaultLayout } from 'react-resizable-panels'
import {
  DEFAULT_SEND_BACK_LIMIT,
  type WireWorkflowEntry,
  type WorkflowProblem,
} from '@shared/workflow'
import {
  addParallelSplit,
  addWorkflowStep,
  connectWorkflowSteps,
  defaultWorkflowYaml,
  inspectWorkflowYaml,
  moveWorkflowStep,
  patchWorkflowMeta,
  patchWorkflowStep,
  removeWorkflowStep,
  type WorkflowAstMetaPatch,
  type WorkflowAstStep,
  type WorkflowAstView,
} from '@shared/workflow-ast'
import { startNewSession } from '@renderer/app/actions'
import { canShow } from '@renderer/app/history'
import { SegmentedControl } from '@renderer/components/affect/segmented-control'
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@renderer/components/ui/alert-dialog'
import { Button } from '@renderer/components/ui/button'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@renderer/components/ui/dropdown-menu'
import {
  ResizableHandle,
  ResizablePanel,
  ResizablePanelGroup,
} from '@renderer/components/ui/resizable'
import { toast } from '@renderer/components/ui/toast'
import { chooseWorkflowSelection } from '@renderer/features/session/new-session/workflow-choice'
import { Glyph } from '@renderer/features/shell/glyph'
import { useNarrowWindow } from '@renderer/features/shell/narrow'
import { SHEET, SHEET_PANEL } from '@renderer/features/shell/sheet'
import { NoDrag, TopBar } from '@renderer/features/shell/top-bar'
import { errorMessage, hostAt } from '@renderer/lib/host'
import { layoutStorage } from '@renderer/lib/storage'
import { cn } from '@renderer/lib/utils'
import { agentsOn, usableAgents, useAgentsStore } from '@renderer/stores/agents'
import { useHostDefaultAgent } from '@renderer/stores/host-scope'
import { useLocalHostLabel, useOtherHosts } from '@renderer/stores/hosts'
import { activeProjects, useProjectsStore } from '@renderer/stores/projects'
import { goBack, openNewSession, openWorkflowEditor } from '@renderer/stores/view'
import { useHostWorkflows, useWorkflowsStore } from '@renderer/stores/workflows'
import { EditorDagCanvas } from './editor-dag-canvas'
import { StepInspector, type InspectorTab } from './step-inspector'
import { YamlPane, type YamlPaneFocusRequest } from './yaml-pane'

type EditorViewMode = 'visual' | 'split' | 'yaml'

interface HistoryStack {
  past: string[]
  future: string[]
}

interface EditorDraft {
  text: string
  pins: Record<string, StepPick>
  execution?: WorkflowExecution
  hash?: string
}
// Keep unsaved YAML in memory only. It can contain local paths or private prompts.
const drafts = new Map<string, EditorDraft>()
export default function WorkflowEditorPage(props: {
  hostId: string | null
  workflowId: string | null
}) {
  const account = useWorkspaceStore((s) => s.email)
  const scope = useWorkspaceStore((s) => s.historyScope)
  const draftKey = JSON.stringify([account, scope, props.hostId, props.workflowId])
  return <Editor key={draftKey} draftKey={draftKey} {...props} />
}
function Editor({
  draftKey,
  workflowId,
  hostId,
}: {
  draftKey: string
  workflowId: string | null
  hostId: string | null
}) {
  const { t } = useTranslation(['tasks', 'common'])
  const narrow = useNarrowWindow()
  const { settings } = useHostWorkflows(hostId)
  const [cached] = useState(() => drafts.get(draftKey))
  const [execution, setExecution] = useState<WorkflowExecution | undefined>(cached?.execution)
  const template = workflowId ? settings?.templateExecution?.[workflowId] : undefined
  const [confirmLeave, setConfirmLeave] = useState(false)
  const [conflict, setConflict] = useState(false)
  const otherHosts = useOtherHosts()
  const localHostLabel = useLocalHostLabel(t('pin.thisComputer'))
  const projects = useProjectsStore((s) => s.projects)
  const { defaultAgent } = useHostDefaultAgent(hostId)

  const [viewMode, setViewMode] = useState<EditorViewMode>('visual')
  const [inspectorTab, setInspectorTab] = useState<InspectorTab>('step')
  // 宽屏在画布模式默认展开属性面板；切分屏/YAML 自动收起以消除 4 列挤压，用户可随时手动开关。
  const [inspectorOpen, setInspectorOpen] = useState(true)
  const [narrowInspectorOpen, setNarrowInspectorOpen] = useState(false)
  const [yamlText, setYamlText] = useState<string>(() => cached?.text ?? defaultWorkflowYaml())
  const [fallbackView, setFallbackView] = useState<WorkflowAstView | null>(
    () => inspectWorkflowYaml(defaultWorkflowYaml()).view,
  )
  const [serverProblems, setServerProblems] = useState<WorkflowProblem[]>([])
  const [entry, setEntry] = useState<WireWorkflowEntry | null>(null)
  const [selectedStepId, setSelectedStepId] = useState<string>('plan')
  const [history, setHistory] = useState<HistoryStack>({ past: [], future: [] })

  const yamlRef = useRef(yamlText)
  const historyRef = useRef(history)
  useEffect(() => {
    yamlRef.current = yamlText
  }, [yamlText])
  useEffect(() => {
    historyRef.current = history
  }, [history])

  const [pins, setPins] = useState<Record<string, StepPick>>(cached?.pins ?? {})
  const [dirty, setDirty] = useState(workflowId === null)
  const [saving, setSaving] = useState(false)
  const loadKey = workflowId ? `${hostId ?? ''}:${workflowId}` : null
  const [loadedKey, setLoadedKey] = useState<string | null>(null)
  const [readFailed, setReadFailed] = useState(false)
  const [attempt, setAttempt] = useState(0)
  const loading = loadKey !== null && loadedKey !== loadKey
  // Record edits synchronously. A save can resolve before the draft persistence effect runs.
  const editVersion = useRef(0)
  const saveLocked = useRef(false)
  const activeEditor = useRef(false)
  useLayoutEffect(() => {
    activeEditor.current = true
    return () => {
      activeEditor.current = false
    }
  }, [])
  const markEdited = useCallback(() => {
    editVersion.current++
    setDirty(true)
  }, [])
  useEffect(() => {
    if (
      loading ||
      !dirty ||
      (!workflowId &&
        !cached &&
        yamlText === defaultWorkflowYaml() &&
        !execution &&
        !Object.keys(pins).length)
    )
      return
    drafts.set(draftKey, {
      text: yamlText,
      pins,
      execution,
      hash: conflict ? cached?.hash : entry?.hash,
    })
    const warn = (event: BeforeUnloadEvent) => {
      event.preventDefault()
      event.returnValue = true
    }
    window.addEventListener('beforeunload', warn)
    return () => window.removeEventListener('beforeunload', warn)
  }, [
    draftKey,
    loading,
    dirty,
    yamlText,
    pins,
    execution,
    entry?.hash,
    conflict,
    cached,
    workflowId,
  ])

  // 顶栏点击原地编辑标题状态
  const [editingTitle, setEditingTitle] = useState(false)
  const [titleDraft, setTitleDraft] = useState('')
  const titleInputRef = useRef<HTMLInputElement>(null)

  // 底部 AI 改写与未保存保护确认框状态
  const [aiPrompt, setAiPrompt] = useState('')
  const [pendingAiInstruction, setPendingAiInstruction] = useState<string | null>(null)
  const [yamlFocusReq, setYamlFocusReq] = useState<YamlPaneFocusRequest | null>(null)

  const { defaultLayout, onLayoutChanged } = useDefaultLayout({
    id: 'kettu-workflow-editor',
    storage: layoutStorage,
  })

  const { defaultLayout: splitLayout, onLayoutChanged: onSplitLayoutChanged } = useDefaultLayout({
    id: 'kettu-workflow-editor-split',
    storage: layoutStorage,
  })

  // 表单与顶栏始终读取即时 AST 视图，彻底解决中文 IME 与快打跳光标/吞字问题；
  // 仅将昂贵的 DAG 画布渲染数据用 useDeferredValue 延迟。
  const inspection = useMemo(() => inspectWorkflowYaml(yamlText), [yamlText])
  const activeView = inspection.view ?? fallbackView
  const steps = useMemo(() => activeView?.steps ?? [], [activeView])
  const deferredDagWorkflow = useDeferredValue(activeView?.workflow ?? null)
  const deferredDagSteps = useDeferredValue(steps)

  useEffect(() => {
    if (!workflowId || !loadKey) return
    let active = true
    hostAt(hostId, 'workflows.read', { workflowId })
      .then((res) => {
        if (!active) return
        if (!res.text?.trim()) {
          setReadFailed(true)
          return
        }
        setEntry(res.entry)
        setPins(cached?.pins ?? res.entry.pins ?? {})
        setConflict(!!cached && cached.hash !== res.entry.hash)
        setServerProblems(res.entry.problems)
        const text = cached?.text ?? res.text
        if (text) {
          setYamlText(text)
          yamlRef.current = text
          const emptyHistory: HistoryStack = { past: [], future: [] }
          historyRef.current = emptyHistory
          setHistory(emptyHistory)
          const parsed = inspectWorkflowYaml(text)
          if (parsed.view) {
            setFallbackView(parsed.view)
            setSelectedStepId(parsed.view.steps[0]?.id ?? '')
          }
        }
        setDirty(!!cached)
        setLoadedKey(loadKey)
      })
      .catch((error: unknown) => {
        if (active) {
          setReadFailed(true)
          toast(errorMessage(error), undefined, { tone: 'warning' })
        }
      })
    return () => {
      active = false
    }
  }, [workflowId, hostId, loadKey, cached, attempt])

  useEffect(() => {
    if (!editingTitle) return
    const input = titleInputRef.current
    if (!input) return
    input.focus()
    input.select()
  }, [editingTitle])

  const selectedStep = useMemo(
    () => steps.find((s) => s.id === selectedStepId) ?? steps[0] ?? null,
    [steps, selectedStepId],
  )

  const localProblems = useMemo(() => inspection.view?.problems ?? [], [inspection.view])
  const allIssues = useMemo(
    () =>
      inspection.syntaxError !== null
        ? [{ at: 'yaml', message: inspection.syntaxError }]
        : [...localProblems, ...serverProblems],
    [inspection.syntaxError, localProblems, serverProblems],
  )
  const totalErrors = allIssues.length
  const isPlugin = entry?.origin?.kind === 'plugin'
  const isCommunity = entry?.origin?.kind === 'community'

  const syncParsedSelection = useCallback((nextText: string, nextSelectedStepId?: string) => {
    const parsed = inspectWorkflowYaml(nextText)
    if (parsed.view) {
      setFallbackView(parsed.view)
      if (nextSelectedStepId !== undefined) {
        setSelectedStepId(nextSelectedStepId)
      } else {
        setSelectedStepId((prev) =>
          parsed.view!.steps.some((s) => s.id === prev) ? prev : (parsed.view!.steps[0]?.id ?? ''),
        )
      }
    }
  }, [])

  const applyYaml = useCallback(
    (nextText: string, nextSelectedStepId?: string) => {
      const prevText = yamlRef.current
      if (nextText !== prevText) {
        const nextHistory: HistoryStack = {
          past: [...historyRef.current.past.slice(-99), prevText],
          future: [],
        }
        historyRef.current = nextHistory
        setHistory(nextHistory)
      }
      yamlRef.current = nextText
      setYamlText(nextText)
      setServerProblems([])
      markEdited()
      syncParsedSelection(nextText, nextSelectedStepId)
    },
    [markEdited, syncParsedSelection],
  )

  // 纯函数状态迁移撤销/重做，彻底消除 updater 内嵌套 setState 导致的 StrictMode 双重弹出问题。
  const handleUndo = useCallback(() => {
    const currentHistory = historyRef.current
    if (currentHistory.past.length === 0) return
    const previous = currentHistory.past[currentHistory.past.length - 1]!
    const current = yamlRef.current
    const nextHistory: HistoryStack = {
      past: currentHistory.past.slice(0, -1),
      future: [current, ...currentHistory.future.slice(0, 99)],
    }
    historyRef.current = nextHistory
    setHistory(nextHistory)
    yamlRef.current = previous
    setYamlText(previous)
    setServerProblems([])
    markEdited()
    syncParsedSelection(previous)
  }, [markEdited, syncParsedSelection])

  const handleRedo = useCallback(() => {
    const currentHistory = historyRef.current
    if (currentHistory.future.length === 0) return
    const next = currentHistory.future[0]!
    const current = yamlRef.current
    const nextHistory: HistoryStack = {
      past: [...currentHistory.past.slice(-99), current],
      future: currentHistory.future.slice(1),
    }
    historyRef.current = nextHistory
    setHistory(nextHistory)
    yamlRef.current = next
    setYamlText(next)
    setServerProblems([])
    markEdited()
    syncParsedSelection(next)
  }, [markEdited, syncParsedSelection])

  // 全局撤销/重做快捷键与窄屏属性面板 Escape 关闭（不抢占输入框与 CodeMirror 原生编辑栈）。
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && narrow && narrowInspectorOpen) {
        event.preventDefault()
        setNarrowInspectorOpen(false)
        return
      }
      const target = event.target as HTMLElement | null
      if (
        target &&
        (target.tagName === 'INPUT' ||
          target.tagName === 'TEXTAREA' ||
          target.tagName === 'SELECT' ||
          target.isContentEditable ||
          target.closest('.cm-editor'))
      ) {
        return
      }
      if (!(event.metaKey || event.ctrlKey) || event.altKey) return
      const key = event.key.toLowerCase()
      if (key === 'z' && !event.shiftKey) {
        event.preventDefault()
        handleUndo()
      } else if ((key === 'z' && event.shiftKey) || key === 'y') {
        event.preventDefault()
        handleRedo()
      }
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [narrow, narrowInspectorOpen, handleUndo, handleRedo])

  // 切换三视图时联动右侧属性面板：进入分屏或 YAML 自动收起，回到画布恢复展开。
  const handleViewModeChange = useCallback((next: EditorViewMode) => {
    setViewMode(next)
    setInspectorOpen(next === 'visual')
  }, [])

  const isInspectorShown = narrow ? narrowInspectorOpen : inspectorOpen
  const toggleInspector = useCallback(() => {
    if (narrow) setNarrowInspectorOpen((v) => !v)
    else setInspectorOpen((v) => !v)
  }, [narrow])

  const openWorkflowSettings = useCallback(() => {
    setInspectorTab('workflow')
    if (narrow) setNarrowInspectorOpen(true)
    else setInspectorOpen(true)
  }, [narrow])

  const handleSelectStep = useCallback(
    (stepId: string) => {
      setSelectedStepId(stepId)
      setInspectorTab('step')
      if (narrow) setNarrowInspectorOpen(true)
      else if (viewMode === 'visual') setInspectorOpen(true)
    },
    [narrow, viewMode],
  )

  const handleJumpFirstError = useCallback(() => {
    const first = allIssues[0]
    setViewMode('yaml')
    setInspectorOpen(false)
    if (first) {
      setYamlFocusReq({ token: Date.now(), at: first.at, message: first.message })
    }
  }, [allIssues])

  const handleConnectSteps = useCallback(
    (sourceStepId: string, targetNodeId: string) => {
      const result = connectWorkflowSteps(yamlRef.current, sourceStepId, targetNodeId)
      if (!result.changed) return
      applyYaml(result.yaml, sourceStepId)
      const toastKey =
        result.kind === 'parallel'
          ? 'editor.connectedParallel'
          : result.kind === 'back'
            ? 'editor.connectedBack'
            : result.kind === 'end'
              ? 'editor.connectedEnd'
              : 'editor.connectedForward'
      toast(t(toastKey), undefined, { tone: 'success' })
    },
    [applyYaml, t],
  )

  const updateMeta = useCallback(
    (patch: WorkflowAstMetaPatch) => {
      const current = yamlRef.current
      const next = patchWorkflowMeta(current, patch)
      if (next !== current) applyYaml(next)
    },
    [applyYaml],
  )

  const updateSelectedStep = useCallback(
    (patch: Partial<WorkflowAstStep>) => {
      if (!selectedStep) return
      const targetId = selectedStep.id
      const current = yamlRef.current
      const next = patchWorkflowStep(current, targetId, patch)
      if (next !== current) {
        if (patch.id && patch.id !== targetId) {
          const renamed = patch.id
          setPins((previous) => {
            const copy = { ...previous }
            if (copy[targetId]) copy[renamed] = copy[targetId]
            delete copy[targetId]
            return copy
          })
        }
        applyYaml(next, patch.id && patch.id !== targetId ? patch.id : targetId)
      }
    },
    [selectedStep, applyYaml],
  )

  const moveStep = useCallback(
    (stepId: string, dir: -1 | 1) => {
      const current = yamlRef.current
      const next = moveWorkflowStep(current, stepId, dir)
      if (next !== current) applyYaml(next, stepId)
    },
    [applyYaml],
  )

  const removeStep = useCallback(
    (stepId: string) => {
      if (steps.length <= 1) {
        toast(t('editor.minStepsToast'), undefined, { tone: 'warning' })
        return
      }
      const current = yamlRef.current
      const next = removeWorkflowStep(current, stepId)
      if (next !== current) applyYaml(next)
    },
    [steps.length, applyYaml, t],
  )

  const addStep = useCallback(
    (by: 'agent' | 'you') => {
      const current = yamlRef.current
      const { yaml: next, stepId } = addWorkflowStep(current, {
        afterStepId: selectedStep?.id ?? null,
        by,
        name: by === 'you' ? t('editor.addHuman') : `${t('editor.addStep')} ${steps.length + 1}`,
        hint: by === 'you' ? '' : t('editor.hintPresetBalanced'),
      })
      if (next !== current && stepId) applyYaml(next, stepId)
    },
    [selectedStep, steps.length, applyYaml, t],
  )

  const handleAddParallelSplit = useCallback(() => {
    const anchor = selectedStep?.id ?? steps[0]?.id
    if (!anchor) return
    const current = yamlRef.current
    const { yaml: next, stepId } = addParallelSplit(current, anchor)
    if (next !== current && stepId) applyYaml(next, stepId)
  }, [selectedStep, steps, applyYaml])

  const startTitleEdit = () => {
    if (inspection.syntaxError) return
    setTitleDraft(activeView?.name ?? '')
    setEditingTitle(true)
  }

  const commitTitleEdit = () => {
    const trimmed = titleDraft.trim()
    if (trimmed && trimmed !== (activeView?.name ?? '')) {
      updateMeta({ name: trimmed })
    }
    setEditingTitle(false)
  }

  const saveAndApprove = async (asCopy = false): Promise<WireWorkflowEntry | null> => {
    if (loading || saveLocked.current || readFailed || !activeEditor.current) return null
    if (inspection.syntaxError) {
      toast(inspection.syntaxError, undefined, { tone: 'warning' })
      return null
    }
    if (conflict && !asCopy) {
      toast(t('execution.conflict'), undefined, { tone: 'warning' })
      return null
    }
    const version = editVersion.current
    const text = yamlRef.current
    saveLocked.current = true
    setSaving(true)
    try {
      const targetId = isPlugin || asCopy ? undefined : (entry?.id ?? workflowId ?? undefined)
      const res = await hostAt(hostId, 'workflows.save', {
        ...(targetId ? { workflowId: targetId } : {}),
        text,
        approve: true,
      })
      let saved = res.entry
      if (!asCopy && activeEditor.current) setEntry(saved)
      if (res.problems.length === 0 && saved.workflow) {
        for (const step of saved.workflow.steps) {
          if (step.by === 'you') continue
          const pin = pins[step.id] ?? null
          if (JSON.stringify(saved.pins?.[step.id] ?? null) === JSON.stringify(pin)) continue
          saved = await hostAt(hostId, 'workflows.pin', {
            workflowId: saved.id,
            stepId: step.id,
            pick: pin,
          })
        }
        if (execution !== undefined || (!targetId && template))
          await changeWorkflowSettings(hostId === null ? LOCAL_SCOPE : hostScope(hostId), {
            execution: execution ?? template,
            executionWorkflowId: saved.id,
          })
      }
      await useWorkflowsStore.getState().load(hostId)
      if (!activeEditor.current) return null
      if (version !== editVersion.current || text !== yamlRef.current) {
        if (!asCopy) setEntry(saved)
        return null
      }
      setEntry(saved)
      setServerProblems(res.problems)
      if (res.problems.length > 0) {
        toast(res.problems[0]!.message, undefined, { tone: 'warning' })
        return null
      }
      setPins(saved.pins ?? {})
      setDirty(false)
      setConflict(false)
      drafts.delete(draftKey)
      toast(t('editor.savedToast', { name: res.entry.name }), undefined, { tone: 'success' })
      if (!targetId || targetId !== res.entry.id) {
        openWorkflowEditor(res.entry.id, hostId)
      }
      return saved
    } catch (error) {
      toast(errorMessage(error), undefined, { tone: 'warning' })
      return null
    } finally {
      saveLocked.current = false
      if (activeEditor.current) setSaving(false)
    }
  }

  const runNow = async () => {
    if (loading || saveLocked.current || readFailed) return
    let target = entry
    if (dirty || !target || target.approval !== 'approved') {
      target = await saveAndApprove()
    }
    if (!target) return
    const project = activeProjects(projects).find((p) => !p.missing) ?? null
    if (project) {
      chooseWorkflowSelection(project.path, { kind: 'library', workflowId: target.id })
    }
    openNewSession(project?.path ?? null, null)
  }

  const dispatchAiRewrite = (instruction: string) => {
    const text = instruction.trim()
    if (!text) return
    const project = activeProjects(projects).find((p) => !p.missing) ?? null
    const agentsState = agentsOn(useAgentsStore.getState(), hostId)
    const available = usableAgents(agentsState.order, agentsState.byId).filter((a) => !a.disabled)
    const pickedAgent =
      (defaultAgent && available.find((a) => a.id === defaultAgent)?.id) ?? available[0]?.id ?? null
    if (!pickedAgent) {
      toast(t('editor.noAgentForAi'), undefined, { tone: 'warning' })
      return
    }
    const prompt = t('editor.aiRewritePrompt', { instruction: text, yaml: yamlRef.current })
    setAiPrompt('')
    void startNewSession(
      pickedAgent,
      project?.path ?? null,
      [{ type: 'text', text: prompt }],
      null,
      null,
      null,
      null,
      hostId,
    )
  }

  // 若存在未保存修改，先弹出保护确认框，绝不静默跳离丢弃改动。
  const requestAiRewrite = (instruction: string) => {
    const text = instruction.trim()
    if (!text) return
    if (dirty) {
      setPendingAiInstruction(text)
      return
    }
    dispatchAiRewrite(text)
  }

  const copyYaml = useCallback(() => {
    void navigator.clipboard.writeText(yamlRef.current).then(() => {
      toast(t('editor.copiedYaml'), undefined, { tone: 'success' })
    })
  }, [t])

  const sendBackLimit = activeView?.sendBackLimit ?? DEFAULT_SEND_BACK_LIMIT
  const localesCount = activeView?.localesCount ?? 0
  const hasComments = activeView?.hasComments ?? false
  const workflowTitle = activeView?.name?.trim() || t('editor.newTitle')
  const needsSave = dirty || entry?.approval !== 'approved'

  const originBadge = useMemo(() => {
    const parts: string[] = []
    if (isPlugin) parts.push(t('editor.originPlugin'))
    else if (isCommunity) parts.push(t('editor.originMarketplaceShort'))
    if (localesCount > 0) parts.push(t('editor.preservedLocalesShort', { count: localesCount }))
    return parts.length > 0 ? parts.join(' · ') : null
  }, [isPlugin, isCommunity, localesCount, t])

  const dagCanvas = (
    <EditorDagCanvas
      workflow={deferredDagWorkflow}
      steps={deferredDagSteps}
      selectedStepId={selectedStep?.id ?? ''}
      localHostLabel={localHostLabel}
      syntaxError={inspection.syntaxError}
      canUndo={history.past.length > 0}
      canRedo={history.future.length > 0}
      originBadge={originBadge}
      onSelectStep={handleSelectStep}
      onMoveStep={moveStep}
      onRemoveStep={removeStep}
      onAddStep={addStep}
      onAddParallelSplit={handleAddParallelSplit}
      onUndo={handleUndo}
      onRedo={handleRedo}
      onOpenWorkflowSettings={openWorkflowSettings}
      onConnectSteps={handleConnectSteps}
    />
  )

  const yamlPane = (
    <YamlPane
      yamlText={yamlText}
      syntaxError={inspection.syntaxError}
      localProblems={localProblems}
      serverProblems={serverProblems}
      localesCount={localesCount}
      hasComments={hasComments}
      focusRequest={yamlFocusReq}
      onChange={(next) => applyYaml(next)}
      onCopy={copyYaml}
    />
  )

  if (loading || readFailed)
    return (
      <div className={cn(SHEET, 'flex h-full min-h-0 flex-1 flex-col')}>
        <TopBar>
          <NoDrag>
            <Button variant="quiet" onClick={() => goBack(canShow)}>
              <Glyph icon={ArrowLeft02Icon} size={15} />
              {t('common:actions.back', 'Back')}
            </Button>
          </NoDrag>
        </TopBar>
        <div
          className="flex flex-1 flex-col items-center justify-center gap-3 px-6 text-center text-small text-secondary"
          role={readFailed ? 'alert' : 'status'}
        >
          {readFailed ? (
            <>
              <p>{t('editor.readFailed')}</p>
              <Button
                variant="outline"
                onClick={() => {
                  setReadFailed(false)
                  setAttempt((n) => n + 1)
                }}
              >
                {t('common:actions.retry')}
              </Button>
            </>
          ) : (
            t('editor.loading')
          )}
        </div>
      </div>
    )
  const leftSheet = (
    <div className={cn(SHEET, 'flex h-full min-h-0 flex-1 flex-col')}>
      {/* 52px 瘦身顶栏：左区 overflow-x-clip + 点击编辑自适应标题；右区配合 @container/top-bar 渐进降级零撞车 */}
      <TopBar className="border-b border-(--border-subtle)">
        <NoDrag className="min-w-0 flex-1 gap-1.5 overflow-x-clip">
          <Button
            variant="quiet"
            size="icon-sm"
            aria-label={t('common:actions.back', 'Back')}
            onClick={() => (dirty ? setConfirmLeave(true) : goBack(canShow))}
            className="shrink-0"
          >
            <Glyph icon={ArrowLeft02Icon} size={15} />
          </Button>
          <Glyph icon={FlowIcon} size={15} className="shrink-0 text-(--control-on)" />
          {editingTitle ? (
            <input
              ref={titleInputRef}
              type="text"
              value={titleDraft}
              placeholder={t('editor.namePlaceholder')}
              onChange={(e) => setTitleDraft(e.target.value)}
              onBlur={commitTitleEdit}
              onKeyDown={(e) => {
                if (e.nativeEvent.isComposing || e.keyCode === 229) return
                if (e.key === 'Enter') {
                  e.preventDefault()
                  commitTitleEdit()
                } else if (e.key === 'Escape') {
                  e.preventDefault()
                  setEditingTitle(false)
                }
              }}
              className="h-7 min-w-28 max-w-64 flex-1 rounded-md border border-(--focus) bg-surface px-2 text-label font-medium text-primary outline-none ring-[2px] ring-(--control-on-tint)"
            />
          ) : (
            <Button
              variant="ghost"
              size="sm"
              title={workflowTitle}
              disabled={!!inspection.syntaxError}
              onClick={startTitleEdit}
              className="-mx-0.5 h-7 min-w-14 max-w-full shrink px-1.5 font-sans text-label font-semibold text-primary"
            >
              <span className="truncate">{workflowTitle}</span>
              {dirty && (
                <span
                  aria-label={t('editor.unsavedChanges')}
                  title={t('editor.unsavedChanges')}
                  className="size-1.5 shrink-0 rounded-full bg-(--control-on)"
                />
              )}
            </Button>
          )}
          {totalErrors > 0 ? (
            <button
              type="button"
              onClick={handleJumpFirstError}
              title={allIssues[0]?.message}
              className="inline-flex h-5.5 shrink-0 items-center gap-1 rounded-full border border-(--danger-border) bg-(--danger-tint) px-2 text-[11px] font-medium whitespace-nowrap text-danger transition-opacity hover:opacity-85"
            >
              <Glyph icon={Alert02Icon} size={11} />
              <span>{t('editor.errorCount', { count: totalErrors })}</span>
            </button>
          ) : (
            <span
              title={t('editor.validLossless')}
              className="inline-flex h-5.5 shrink-0 items-center gap-1 rounded-full bg-(--success-tint) px-1.75 text-[11px] font-medium whitespace-nowrap text-success"
            >
              <Glyph icon={Tick02Icon} size={11} />
              <span className="@max-[42rem]/top-bar:hidden">{t('editor.validShort')}</span>
            </span>
          )}
        </NoDrag>

        <NoDrag className="flex shrink-0 items-center gap-1.5">
          <SegmentedControl<EditorViewMode>
            aria-label={t('editor.modeVisual')}
            variant="tray"
            size="sm"
            value={viewMode}
            onChange={handleViewModeChange}
            options={[
              { value: 'visual', label: t('editor.modeVisual') },
              { value: 'split', label: t('editor.modeSplit') },
              { value: 'yaml', label: t('editor.modeYaml') },
            ]}
          />

          <Button
            size="sm"
            variant={needsSave ? 'default' : 'outline'}
            disabled={saving || !!inspection.syntaxError}
            title={
              saving
                ? t('editor.saving')
                : needsSave
                  ? t('editor.saveApprove')
                  : t('editor.savedApproved')
            }
            onClick={() => void saveAndApprove(false)}
          >
            <Glyph icon={Shield01Icon} size={12} />
            <span className="@max-[36rem]/top-bar:hidden">
              {saving
                ? t('editor.saving')
                : needsSave
                  ? t('editor.saveApprove')
                  : t('editor.savedShort')}
            </span>
          </Button>

          <Button
            size="sm"
            disabled={saving || totalErrors > 0}
            title={t('editor.runNow')}
            onClick={() => void runNow()}
          >
            <Glyph icon={PlayIcon} size={12} />
            <span className="@max-[31rem]/top-bar:hidden">{t('editor.runShort')}</span>
          </Button>

          <DropdownMenu>
            <DropdownMenuTrigger
              render={
                <Button
                  variant="quiet"
                  size="icon-sm"
                  aria-label={t('editor.moreActions')}
                  title={t('editor.moreActions')}
                  className="shrink-0"
                />
              }
            >
              <Glyph icon={MoreHorizontalIcon} size={15} />
            </DropdownMenuTrigger>
            <DropdownMenuContent align="end">
              <DropdownMenuItem
                disabled={saving || !!inspection.syntaxError}
                onClick={() => void saveAndApprove(true)}
              >
                <Glyph icon={Copy01Icon} size={14} />
                <span>{t('editor.saveAsCopy')}</span>
              </DropdownMenuItem>
              <DropdownMenuItem onClick={copyYaml}>
                <Glyph icon={CodeIcon} size={14} />
                <span>{t('editor.copyYaml')}</span>
              </DropdownMenuItem>
              <DropdownMenuItem onClick={openWorkflowSettings}>
                <Glyph icon={Settings02Icon} size={14} />
                <span>{t('editor.openWorkflowSettings')}</span>
              </DropdownMenuItem>
              {entry?.hash && (
                <>
                  <DropdownMenuSeparator />
                  <div className="flex items-center justify-between gap-4 px-2 py-1 text-[11px] text-tertiary">
                    <span>{t('editor.hashLabel')}</span>
                    <span className="font-mono">sha256:{entry.hash.slice(0, 8)}</span>
                  </div>
                </>
              )}
            </DropdownMenuContent>
          </DropdownMenu>

          <Button
            variant="quiet"
            size="icon-sm"
            aria-label={isInspectorShown ? t('editor.closeInspector') : t('editor.openInspector')}
            title={isInspectorShown ? t('editor.closeInspector') : t('editor.openInspector')}
            aria-pressed={isInspectorShown}
            onClick={toggleInspector}
            className={cn('shrink-0', isInspectorShown && 'bg-hover text-primary')}
          >
            <Glyph icon={SidebarRightIcon} size={15} />
          </Button>
        </NoDrag>
      </TopBar>

      {/* 主编辑区：画布 | 分屏（DAG + 无损 YAML）| YAML */}
      {viewMode === 'visual' ? (
        dagCanvas
      ) : viewMode === 'yaml' ? (
        yamlPane
      ) : (
        <ResizablePanelGroup
          orientation={narrow ? 'vertical' : 'horizontal'}
          defaultLayout={splitLayout}
          onLayoutChanged={onSplitLayoutChanged}
          className="min-h-0 flex-1"
        >
          <ResizablePanel
            id="workflow-editor-split-dag"
            defaultSize="52%"
            minSize="30%"
            className="flex min-h-0 min-w-0 flex-col"
          >
            {dagCanvas}
          </ResizablePanel>
          <ResizableHandle className="app-region-no-drag bg-(--border-subtle) data-[orientation=horizontal]:w-px data-[orientation=vertical]:h-px" />
          <ResizablePanel
            id="workflow-editor-split-yaml"
            defaultSize="48%"
            minSize="28%"
            className="flex min-h-0 min-w-0 flex-col"
          >
            {yamlPane}
          </ResizablePanel>
        </ResizablePanelGroup>
      )}

      {/* 底部单行紧凑 AI 改写条（原 92px 双行压缩为单行，释放垂直空间） */}
      <div className="@container/ai-bar border-t border-(--border-subtle) bg-app px-3 py-2">
        <div className="flex h-8 items-center gap-2 rounded-xl bg-subtle px-2.5 focus-within:bg-surface focus-within:ring-[1.5px] focus-within:ring-[color-mix(in_srgb,var(--agent-violet)_42%,transparent)]">
          <Glyph icon={SparklesIcon} size={14} className="shrink-0 text-(--agent-violet)" />
          <input
            type="text"
            value={aiPrompt}
            placeholder={t('editor.aiPlaceholder')}
            onChange={(e) => setAiPrompt(e.target.value)}
            onKeyDown={(e) => {
              if (e.nativeEvent.isComposing || e.keyCode === 229) return
              if (e.key === 'Enter' && aiPrompt.trim()) {
                e.preventDefault()
                requestAiRewrite(aiPrompt)
              }
            }}
            className="min-w-0 flex-1 bg-transparent text-meta text-primary outline-none placeholder:text-tertiary"
          />
          <div className="hidden shrink-0 items-center gap-1 @min-[34rem]/ai-bar:flex">
            <button
              type="button"
              onClick={() => requestAiRewrite(t('editor.aiPresetReview'))}
              className="h-5.5 rounded-full bg-surface px-2 text-[11px] font-medium text-secondary shadow-(--thread-card-shadow) transition-colors hover:bg-[color-mix(in_srgb,var(--agent-violet)_12%,transparent)] hover:text-(--agent-violet)"
            >
              {t('editor.aiPresetReviewShort')}
            </button>
            <button
              type="button"
              onClick={() => requestAiRewrite(t('editor.aiPresetCross'))}
              className="h-5.5 rounded-full bg-surface px-2 text-[11px] font-medium text-secondary shadow-(--thread-card-shadow) transition-colors hover:bg-[color-mix(in_srgb,var(--agent-violet)_12%,transparent)] hover:text-(--agent-violet)"
            >
              {t('editor.aiPresetCrossShort')}
            </button>
          </div>
          <Button size="xs" disabled={!aiPrompt.trim()} onClick={() => requestAiRewrite(aiPrompt)}>
            <Glyph icon={ArrowUp02Icon} size={11} />
            <span>{t('editor.aiSendShort')}</span>
          </Button>
        </div>
      </div>

      {/* AI 改写前未保存改动保护弹窗 */}
      <AlertDialog open={confirmLeave} onOpenChange={setConfirmLeave}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{t('editor.aiUnsavedTitle')}</AlertDialogTitle>
            <AlertDialogDescription>{t('execution.leave')}</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>{t('common:actions.cancel')}</AlertDialogCancel>
            <Button
              variant="outline"
              size="dialog"
              disabled={saving}
              onClick={() => {
                drafts.delete(draftKey)
                setDirty(false)
                setConfirmLeave(false)
                goBack(canShow)
              }}
            >
              {t('execution.discard')}
            </Button>
            <AlertDialogAction disabled={saving} onClick={() => goBack(canShow)}>
              {t('execution.keep')}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
      <AlertDialog
        open={pendingAiInstruction !== null}
        onOpenChange={(open) => {
          if (!open) setPendingAiInstruction(null)
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{t('editor.aiUnsavedTitle')}</AlertDialogTitle>
            <AlertDialogDescription>{t('editor.aiUnsavedDesc')}</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>{t('common:actions.cancel', 'Cancel')}</AlertDialogCancel>
            <Button
              size="dialog"
              variant="outline"
              onClick={() => {
                const instruction = pendingAiInstruction
                setPendingAiInstruction(null)
                if (instruction) dispatchAiRewrite(instruction)
              }}
            >
              {t('editor.aiProceedWithoutSave')}
            </Button>
            <AlertDialogAction
              disabled={saving || !!inspection.syntaxError}
              onClick={() => {
                const instruction = pendingAiInstruction
                setPendingAiInstruction(null)
                if (!instruction) return
                void saveAndApprove(false).then((saved) => {
                  if (saved) dispatchAiRewrite(instruction)
                })
              }}
            >
              {t('editor.aiSaveAndProceed')}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  )

  const rightSheet = (
    <StepInspector
      hostId={hostId}
      pinned={selectedStep ? pins[selectedStep.id] : undefined}
      executionOptions={
        settings?.execution ? (
          <ExecutionOptions
            value={execution ?? template ?? {}}
            defaults={settings.execution}
            disabled={saving}
            onChange={(next) => {
              setExecution(next)
              markEdited()
            }}
          />
        ) : null
      }
      modelDefaults={
        selectedStep && selectedStep.by !== 'you' ? (
          <div className="rounded-xl bg-surface shadow-(--thread-card-shadow)">
            <WorkflowStepInspector
              key={JSON.stringify([hostId, entry?.id, selectedStep.id, selectedStep.host])}
              step={{
                id: selectedStep.id,
                host: selectedStep.host ?? undefined,
                reviewOf: selectedStep.reviewOf ?? [],
                hint: null,
              }}
              stepIndex={steps.findIndex((s) => s.id === selectedStep.id)}
              stepTitle={selectedStep.name || selectedStep.id}
              hostId={hostId}
              sessionPick={null}
              workflowPin={pins[selectedStep.id] ?? null}
              draftPin={null}
              onPinChange={(pick) => {
                setPins((previous) => {
                  const next = { ...previous }
                  if (pick) next[selectedStep.id] = pick
                  else delete next[selectedStep.id]
                  return next
                })
                markEdited()
              }}
            />
          </div>
        ) : null
      }
      tab={inspectorTab}
      onTabChange={setInspectorTab}
      step={selectedStep}
      allSteps={steps}
      workflow={activeView?.workflow ?? null}
      workflowName={activeView?.name ?? ''}
      workflowDescription={activeView?.description ?? ''}
      workflowWhen={activeView?.when ?? ''}
      globalSendBackLimit={sendBackLimit}
      maxRounds={activeView?.maxRounds ?? null}
      maxDurationMinutes={activeView?.maxDurationMinutes ?? null}
      localesCount={localesCount}
      hasComments={hasComments}
      entry={entry}
      isPlugin={isPlugin}
      isCommunity={isCommunity}
      saving={saving}
      otherHosts={otherHosts}
      localHostLabel={localHostLabel}
      disabled={!!inspection.syntaxError}
      onPatchStep={updateSelectedStep}
      onPatchMeta={updateMeta}
      onSaveAsCopy={() => void saveAndApprove(true)}
      onCopyYaml={copyYaml}
      onClose={() => {
        if (narrow) setNarrowInspectorOpen(false)
        else setInspectorOpen(false)
      }}
    />
  )

  if (narrow) {
    return (
      <div className="relative flex h-full min-h-0 flex-1">
        {leftSheet}
        {narrowInspectorOpen && (
          <div className="absolute inset-0 z-20 flex bg-(--bg-desk)">{rightSheet}</div>
        )}
      </div>
    )
  }

  if (!inspectorOpen) return leftSheet

  return (
    <ResizablePanelGroup
      orientation="horizontal"
      defaultLayout={defaultLayout}
      onLayoutChanged={onLayoutChanged}
      className="h-full min-h-0 flex-1"
    >
      <ResizablePanel
        id="workflow-editor-main"
        minSize={440}
        style={SHEET_PANEL}
        className="flex min-w-0 flex-col"
      >
        {leftSheet}
      </ResizablePanel>
      <ResizableHandle className="app-region-no-drag w-2 bg-transparent after:hidden" />
      <ResizablePanel
        id="workflow-editor-props"
        defaultSize="372px"
        minSize={312}
        maxSize="46%"
        style={SHEET_PANEL}
        className="flex min-w-0 flex-col"
      >
        {rightSheet}
      </ResizablePanel>
    </ResizablePanelGroup>
  )
}
