import { lazy, memo, Suspense } from 'react'
import { useThreadsStore } from '@renderer/stores/threads'
import {
  AgentEntry,
  CompactionEntry,
  GitEventEntry,
  NoticeEntry,
  SessionMessageEntry,
  ThoughtEntry,
  TurnEndEntry,
  UserEntry,
} from './basic'
import { SessionStartedEntry } from './session-started-entry'
import { SubagentCard } from './subagent-card'
import { ToolCard } from './tool-card'

// Specialized card entries are loaded on demand so typical coding sessions keep the initial bundle lean.
const ArtifactEntry = lazy(() =>
  import('./artifact-entry').then((m) => ({ default: m.ArtifactEntry })),
)
const BrowserOriginEntry = lazy(() =>
  import('./browser-origin-entry').then((m) => ({ default: m.BrowserOriginEntry })),
)
const ControlAskEntry = lazy(() =>
  import('./control-ask-entry').then((m) => ({ default: m.ControlAskEntry })),
)
const ControlNoteEntry = lazy(() =>
  import('./control-note-entry').then((m) => ({ default: m.ControlNoteEntry })),
)
const DeviceAccessEntry = lazy(() =>
  import('./device-access-entry').then((m) => ({ default: m.DeviceAccessEntry })),
)
const SurfaceAccessEntry = lazy(() =>
  import('./surface-access-entry').then((m) => ({ default: m.SurfaceAccessEntry })),
)
const MarketPublishEntry = lazy(() =>
  import('./market-publish-entry').then((m) => ({ default: m.MarketPublishEntry })),
)
const PluginDenialEntry = lazy(() =>
  import('./plugin-denial-entry').then((m) => ({ default: m.PluginDenialEntry })),
)
const RoutineChangeEntry = lazy(() =>
  import('./routine-change-entry').then((m) => ({ default: m.RoutineChangeEntry })),
)
const McpChangeEntry = lazy(() =>
  import('./mcp-change-entry').then((m) => ({ default: m.McpChangeEntry })),
)
const BotChangeEntry = lazy(() =>
  import('./bot-change-entry').then((m) => ({ default: m.BotChangeEntry })),
)
const BotTargetAccessEntry = lazy(() =>
  import('./bot-target-access-entry').then((m) => ({ default: m.BotTargetAccessEntry })),
)
const BotSshAccessEntry = lazy(() =>
  import('./bot-ssh-access-entry').then((m) => ({ default: m.BotSshAccessEntry })),
)
const BotEventEntry = lazy(() =>
  import('./bot-event-entry').then((m) => ({ default: m.BotEventEntry })),
)
const BotDispatchEntry = lazy(() =>
  import('./bot-dispatch-entry').then((m) => ({ default: m.BotDispatchEntry })),
)
const BotReceiptEntry = lazy(() =>
  import('./bot-receipt-entry').then((m) => ({ default: m.BotReceiptEntry })),
)
const BotNoticeEntry = lazy(() =>
  import('./bot-notice-entry').then((m) => ({ default: m.BotNoticeEntry })),
)
const BotDeliveryEntry = lazy(() =>
  import('./bot-delivery-entry').then((m) => ({ default: m.BotDeliveryEntry })),
)
const BotHandoffEntry = lazy(() =>
  import('./bot-handoff-entry').then((m) => ({ default: m.BotHandoffEntry })),
)
const BotWorkRequestEntry = lazy(() =>
  import('./bot-work-request-entry').then((m) => ({ default: m.BotWorkRequestEntry })),
)
const BotChannelReplyEntry = lazy(() =>
  import('./bot-channel-reply-entry').then((m) => ({ default: m.BotChannelReplyEntry })),
)
const SettingsChangeEntry = lazy(() =>
  import('./settings-change-entry').then((m) => ({ default: m.SettingsChangeEntry })),
)
const MemoryEntry = lazy(() => import('./memory-entry').then((m) => ({ default: m.MemoryEntry })))
const ComputerAppEntry = lazy(() =>
  import('./computer-app-entry').then((m) => ({ default: m.ComputerAppEntry })),
)
const ProblemReportEntry = lazy(() =>
  import('./problem-report-entry').then((m) => ({ default: m.ProblemReportEntry })),
)
const ProjectHooksEntry = lazy(() =>
  import('./project-hooks-entry').then((m) => ({ default: m.ProjectHooksEntry })),
)
const ProjectMcpEntry = lazy(() =>
  import('./project-mcp-entry').then((m) => ({ default: m.ProjectMcpEntry })),
)
const ComputerSetupEntry = lazy(() =>
  import('./computer-setup-entry').then((m) => ({ default: m.ComputerSetupEntry })),
)
const FileAccessEntry = lazy(() =>
  import('./file-access-entry').then((m) => ({ default: m.FileAccessEntry })),
)
const RemoteDelegationEntry = lazy(() =>
  import('./remote-delegation-entry').then((m) => ({ default: m.RemoteDelegationEntry })),
)
const SshAccessEntry = lazy(() =>
  import('./ssh-access-entry').then((m) => ({ default: m.SshAccessEntry })),
)
const SshAlertEntry = lazy(() =>
  import('./ssh-alert-entry').then((m) => ({ default: m.SshAlertEntry })),
)
const SshExecEntry = lazy(() =>
  import('./ssh-exec-entry').then((m) => ({ default: m.SshExecEntry })),
)
const TakeoverEntry = lazy(() =>
  import('./takeover-entry').then((m) => ({ default: m.TakeoverEntry })),
)
const TaskDeliveryEntry = lazy(() =>
  import('./task-delivery-entry').then((m) => ({ default: m.TaskDeliveryEntry })),
)
const GenUiEntry = lazy(() =>
  import('../genui/genui-card').then((m) => ({ default: m.GenUiEntry })),
)
const DecisionThreadCard = lazy(() =>
  import('../decision/decision-card').then((m) => ({ default: m.DecisionThreadCard })),
)

/** One thread entry, by its kind. */
export const Entry = memo(function Entry({
  sessionId,
  entryId,
  endId,
  projectPath,
  agentName,
}: {
  sessionId: string
  entryId: string
  /** A message's turn end, when the turn got no reply. */
  endId?: string
  projectPath: string
  agentName: string
}) {
  const kind = useThreadsStore((s) => s.replicas[sessionId]?.state?.byId[entryId]?.kind)
  const props = { sessionId, entryId }
  switch (kind) {
    case 'user':
      return <UserEntry {...props} endId={endId} />
    case 'agent':
      return <AgentEntry {...props} />
    case 'thought':
      return <ThoughtEntry {...props} />
    case 'tool':
      return <ToolCard {...props} projectPath={projectPath} agentName={agentName} />
    case 'subagent':
      return <SubagentCard {...props} />
    case 'session_started':
      return <SessionStartedEntry {...props} />
    case 'session_message':
      return <SessionMessageEntry {...props} />
    case 'plan':
      return null
    case 'notice':
      return <NoticeEntry {...props} projectPath={projectPath} />
    case 'compaction':
      return <CompactionEntry {...props} />
    case 'turn_end':
      return <TurnEndEntry {...props} />
    case 'git':
      return <GitEventEntry {...props} />
    default:
      return (
        <Suspense fallback={null}>
          <LazyEntry kind={kind} sessionId={sessionId} entryId={entryId} agentName={agentName} />
        </Suspense>
      )
  }
})

function LazyEntry({
  kind,
  sessionId,
  entryId,
  agentName,
}: {
  kind: string | undefined
  sessionId: string
  entryId: string
  agentName: string
}) {
  const props = { sessionId, entryId }
  switch (kind) {
    case 'takeover':
      return <TakeoverEntry {...props} />
    case 'artifact':
      return <ArtifactEntry {...props} />
    case 'browser_origin':
      return <BrowserOriginEntry {...props} agentName={agentName} />
    case 'device_access':
      return <DeviceAccessEntry {...props} agentName={agentName} />
    case 'surface_access':
      return <SurfaceAccessEntry {...props} agentName={agentName} />
    case 'computer_app':
      return <ComputerAppEntry {...props} agentName={agentName} />
    case 'computer_setup':
      return <ComputerSetupEntry {...props} agentName={agentName} />
    case 'file_access':
      return <FileAccessEntry {...props} agentName={agentName} />
    case 'project_mcp':
      return <ProjectMcpEntry {...props} agentName={agentName} />
    case 'project_hooks':
      return <ProjectHooksEntry {...props} agentName={agentName} />
    case 'problem_report':
      return <ProblemReportEntry {...props} agentName={agentName} />
    case 'memory':
      return <MemoryEntry {...props} agentName={agentName} />
    case 'market_publish':
      return <MarketPublishEntry {...props} agentName={agentName} />
    case 'settings_change':
      return <SettingsChangeEntry {...props} agentName={agentName} />
    case 'routine_change':
      return <RoutineChangeEntry {...props} agentName={agentName} />
    case 'mcp_change':
      return <McpChangeEntry {...props} agentName={agentName} />
    case 'bot_change':
      return <BotChangeEntry {...props} agentName={agentName} />
    case 'bot_target_access':
      return <BotTargetAccessEntry {...props} />
    case 'bot_ssh_access':
      return <BotSshAccessEntry {...props} />
    case 'bot_event':
      return <BotEventEntry {...props} />
    case 'bot_dispatch':
      return <BotDispatchEntry {...props} />
    case 'bot_receipt':
      return <BotReceiptEntry {...props} />
    case 'bot_notice':
      return <BotNoticeEntry {...props} />
    case 'bot_delivery':
      return <BotDeliveryEntry {...props} />
    case 'bot_handoff':
      return <BotHandoffEntry {...props} />
    case 'bot_work_request':
      return <BotWorkRequestEntry {...props} />
    case 'bot_channel_reply':
      return <BotChannelReplyEntry {...props} />
    case 'control_ask':
      return <ControlAskEntry {...props} agentName={agentName} />
    case 'control_note':
      return <ControlNoteEntry {...props} />
    case 'task_delivery':
      return <TaskDeliveryEntry {...props} />
    case 'plugin_denial':
      return <PluginDenialEntry {...props} />
    case 'remote_delegation':
      return <RemoteDelegationEntry {...props} />
    case 'ssh_access':
      return <SshAccessEntry {...props} agentName={agentName} />
    case 'ssh_exec':
      return <SshExecEntry {...props} agentName={agentName} />
    case 'ssh_alert':
      return <SshAlertEntry {...props} />
    case 'genui':
      return <GenUiEntry {...props} />
    case 'decision':
      return <DecisionThreadCard {...props} agentName={agentName} />
    default:
      return null
  }
}
