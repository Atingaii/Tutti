import type { ToolEntry } from '@shared/thread'

// Only answers to a visible request keep a permission card. Newer hosts also send 'side'.
export function needsPermissionCard(result: ToolEntry['permissionResult']): boolean {
  if (!result) return false
  if (typeof result !== 'object') return true
  const by: string | undefined = result.by
  return by !== 'bot' && by !== 'task' && by !== 'routine' && by !== 'side'
}
