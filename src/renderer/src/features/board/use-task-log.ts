import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import type { HarnessId } from '@shared/agents'
import type { ToolEntry } from '@shared/thread'
import { useOutputsEpoch } from '@renderer/features/sidebar/use-outputs'
import { errorMessage, hostAt, sessionHost } from '@renderer/lib/host'
import { extractToolRun, type SessionCommandRun } from './command-runs-model'

const LOG_PAGE_BYTES = 64 * 1024
const POLL_MS = 2_000

export interface CommandLogViewState {
  /** 当前展示的完整日志文本（含已向上加载的更早历史段）。 */
  text: string
  /** 当前展示区最前段的字节偏移（> 0 时可点击加载更早日志）。 */
  startOffset: number
  /** 日志总字节数。 */
  totalBytes: number
  /** 是否还有更早的日志片段可供分页加载。 */
  hasEarlier: boolean
  /** 脱敏展示用的本地日志路径（如 `~/.gemini/.../task-88.log`）。 */
  logPath: string | null
  /** 初次加载中状态。 */
  loading: boolean
  /** 正在向前分页加载更早日志。 */
  loadingEarlier: boolean
  /** 最近一次读取失败的错误信息。 */
  error: string | null
  /** 触发向前加载更早一页日志。 */
  loadEarlier: () => void
}

interface RemoteLogSnapshot {
  /** 当前快照归属的 `sessionId:taskId` 键，用于无 effect 同步重置不同任务的视图状态。 */
  key: string | null
  /** 用户通过「加载更早日志」拼出的历史前缀文本（对应 `[startOffset, tailAnchorOffset)`）。 */
  earlierPrefix: string
  startOffset: number
  /** 尾部刷新锚点：最新一次非分页拉取的起始偏移，用于安全保留更早历史段。 */
  tailAnchorOffset: number
  tailText: string
  totalBytes: number
  hasEarlier: boolean
  logPath: string | null
  loadingEarlier: boolean
  error: string | null
}

const EMPTY_REMOTE: RemoteLogSnapshot = {
  key: null,
  earlierPrefix: '',
  startOffset: 0,
  tailAnchorOffset: 0,
  tailText: '',
  totalBytes: 0,
  hasEarlier: false,
  logPath: null,
  loadingEarlier: false,
  error: null,
}

function utf8ByteLength(text: string): number {
  return new TextEncoder().encode(text).length
}

/** Summaries and digested transcript calls share the same on-demand entry read. */
export function useCommandEntry(
  sessionId: string,
  summaryHost: string | null,
  run: SessionCommandRun | null,
  projectPath: string,
  harness: HarnessId | null,
) {
  const hostId = sessionHost(sessionId) ?? summaryHost
  const epoch = useOutputsEpoch()
  const entryId = run?.needsEntry ? run.entryId : undefined
  const key = JSON.stringify([epoch, hostId, sessionId, entryId, run?.status])
  const [read, setRead] = useState<{
    key: string
    entry?: ToolEntry
    error?: string
  } | null>(null)
  useEffect(() => {
    if (!entryId) return
    let active = true
    void hostAt(hostId, 'sessions.entry', { sessionId, entryId }).then(
      (entry) => {
        if (active)
          setRead({ key, entry: entry.kind === 'tool' && entry.id === entryId ? entry : undefined })
      },
      (error: unknown) => {
        if (active) setRead({ key, error: errorMessage(error) })
      },
    )
    return () => {
      active = false
    }
  }, [entryId, hostId, key, sessionId])

  const current = entryId && read?.key === key ? read : null
  const selected = useMemo(() => {
    if (!run || !current?.entry) return run
    const details = extractToolRun(current.entry, projectPath, harness)
    if (!details) return run
    return {
      ...run,
      command: run.taskCommand ?? details.command,
      exitCode: run.exitCode ?? details.exitCode,
      entryOutput: details.output,
      needsEntry: false,
    }
  }, [current, harness, projectPath, run])
  return { selected, loading: !!entryId && !current, error: current?.error }
}

/**
 * 居中完整运行记录弹窗的日志读取 Hook：
 * - 对于支持实时日志的后台任务：走 `sessions.taskLog` 分段加载（自动兼容旧远端主机降级到 `sessions.taskOutput`），
 *   运行中每 2 秒增量刷新尾部并保留用户已经向上翻出的更早日志；
 * - 对于会话内的普通 shell 命令：直接响应 `run.entryOutput`，零多余网络请求。
 */
export function useCommandLog(
  sessionId: string,
  summaryHost: string | null,
  run: SessionCommandRun | null,
  enabled: boolean,
): CommandLogViewState {
  const epoch = useOutputsEpoch()
  const hostId = sessionHost(sessionId) ?? summaryHost
  const canPollRemote = Boolean(
    enabled && run && run.taskId && run.outputReadable && !run.isSchedule,
  )
  const taskId = run?.taskId ?? null
  const activeKey =
    canPollRemote && taskId ? JSON.stringify([epoch, hostId, sessionId, taskId]) : null
  const live = run?.status === 'running'
  const [remote, setRemote] = useState<RemoteLogSnapshot>(EMPTY_REMOTE)
  const latestRef = useRef<RemoteLogSnapshot>(EMPTY_REMOTE)

  useEffect(() => {
    latestRef.current = remote
  }, [remote])

  const fetchSlice = useCallback(
    async (
      targetSessionId: string,
      targetTaskId: string,
      params: { maxBytes?: number; beforeOffset?: number },
    ) => {
      try {
        return await hostAt(hostId, 'sessions.taskLog', {
          sessionId: targetSessionId,
          taskId: targetTaskId,
          ...params,
        })
      } catch (err) {
        // 兼容未升级 `sessions.taskLog` 的旧远端主机，仅在首屏尾部拉取时降级回退 `sessions.taskOutput`。
        if (params.beforeOffset === undefined) {
          const msg = errorMessage(err)
          if (/unknown method|not found|unsupported/i.test(msg)) {
            const fallback = await hostAt(hostId, 'sessions.taskOutput', {
              sessionId: targetSessionId,
              taskId: targetTaskId,
            })
            const bytes = utf8ByteLength(fallback.output)
            return {
              output: fallback.output,
              startOffset: 0,
              endOffset: bytes,
              totalBytes: bytes,
              hasEarlier: fallback.truncated,
              logPath: null,
            }
          }
        }
        throw err
      }
    },
    [hostId],
  )

  useEffect(() => {
    if (!activeKey || !taskId) return
    let active = true
    let inFlight = false

    const pollTail = () => {
      if (inFlight) return
      inFlight = true
      const prev = latestRef.current.key === activeKey ? latestRef.current : EMPTY_REMOTE
      const windowBytes =
        prev.earlierPrefix !== '' && prev.totalBytes > prev.tailAnchorOffset
          ? Math.min(
              512 * 1024,
              Math.max(LOG_PAGE_BYTES, prev.totalBytes - prev.tailAnchorOffset + LOG_PAGE_BYTES),
            )
          : LOG_PAGE_BYTES
      void fetchSlice(sessionId, taskId, { maxBytes: windowBytes })
        .then((res) => {
          if (!active) return
          setRemote((cur) => {
            const same = cur.key === activeKey
            const keepEarlier =
              same && cur.earlierPrefix !== '' && res.startOffset === cur.tailAnchorOffset
            if (keepEarlier) {
              return {
                ...cur,
                tailText: res.output,
                totalBytes: res.totalBytes,
                logPath: res.logPath ?? cur.logPath,
                error: null,
              }
            }
            return {
              key: activeKey,
              earlierPrefix: '',
              startOffset: res.startOffset,
              tailAnchorOffset: res.startOffset,
              tailText: res.output,
              totalBytes: res.totalBytes,
              hasEarlier: res.hasEarlier,
              logPath: res.logPath ?? null,
              loadingEarlier: same ? cur.loadingEarlier : false,
              error: null,
            }
          })
        })
        .catch((err: unknown) => {
          if (!active) return
          setRemote((cur) => ({
            ...(cur.key === activeKey ? cur : { ...EMPTY_REMOTE, key: activeKey }),
            error: errorMessage(err),
          }))
        })
        .finally(() => {
          inFlight = false
        })
    }

    pollTail()
    const timer = live ? setInterval(pollTail, POLL_MS) : undefined
    return () => {
      active = false
      if (timer !== undefined) clearInterval(timer)
    }
  }, [activeKey, sessionId, taskId, live, fetchSlice])

  const loadEarlier = useCallback(() => {
    if (!activeKey || !taskId) return
    const cur = latestRef.current
    if (cur.key !== activeKey || !cur.hasEarlier || cur.loadingEarlier || cur.startOffset <= 0) {
      return
    }
    const beforeOffset = cur.startOffset
    setRemote((prev) =>
      prev.key === activeKey ? { ...prev, loadingEarlier: true, error: null } : prev,
    )
    void fetchSlice(sessionId, taskId, {
      maxBytes: LOG_PAGE_BYTES,
      beforeOffset,
    })
      .then((res) => {
        setRemote((prev) => {
          if (prev.key !== activeKey) return prev
          const combinedEarlier = prev.earlierPrefix
            ? `${res.output}${prev.earlierPrefix}`
            : res.output
          return {
            ...prev,
            earlierPrefix: combinedEarlier,
            startOffset: res.startOffset,
            hasEarlier: res.hasEarlier,
            totalBytes: Math.max(prev.totalBytes, res.totalBytes),
            logPath: res.logPath ?? prev.logPath,
            loadingEarlier: false,
            error: null,
          }
        })
      })
      .catch((err: unknown) => {
        setRemote((prev) =>
          prev.key === activeKey
            ? { ...prev, loadingEarlier: false, error: errorMessage(err) }
            : prev,
        )
      })
  }, [activeKey, sessionId, taskId, fetchSlice])

  if (!run) {
    return {
      text: '',
      startOffset: 0,
      totalBytes: 0,
      hasEarlier: false,
      logPath: null,
      loading: false,
      loadingEarlier: false,
      error: null,
      loadEarlier,
    }
  }

  if (activeKey) {
    const matched = remote.key === activeKey
    const current = matched ? remote : EMPTY_REMOTE
    const mergedRemote = current.earlierPrefix
      ? `${current.earlierPrefix}${current.tailText}`
      : current.tailText
    // 远端尚未落盘或为空时，若有对话流静态输出则平滑兜底展示。
    const text = mergedRemote !== '' ? mergedRemote : (run.entryOutput ?? '')
    const fallbackBytes =
      text !== '' && current.totalBytes === 0 ? utf8ByteLength(text) : current.totalBytes
    return {
      text,
      startOffset: current.startOffset,
      totalBytes: fallbackBytes,
      hasEarlier: current.hasEarlier,
      logPath: current.logPath,
      loading: !matched && text === '',
      loadingEarlier: current.loadingEarlier,
      error: current.error,
      loadEarlier,
    }
  }

  const staticText = run.entryOutput ?? ''
  return {
    text: staticText,
    startOffset: 0,
    totalBytes: staticText ? utf8ByteLength(staticText) : 0,
    hasEarlier: false,
    logPath: null,
    loading: false,
    loadingEarlier: false,
    error: null,
    loadEarlier,
  }
}
