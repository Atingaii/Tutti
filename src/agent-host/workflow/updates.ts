// Sends a task's changes to the clients, a burst of them as one. Every save of a task sends the
// whole of it, and a step that starts saves several times in a row.

import type { TaskView } from '@shared/workflow'

export const UPDATE_GAP_MS = 50

export class TaskUpdates {
  /** The tasks sent within the last gap, each with what has come since, if anything. */
  private readonly recent = new Map<string, { timer: NodeJS.Timeout; latest: TaskView | null }>()

  private closed = false

  close(): void {
    this.closed = true
    for (const { timer } of this.recent.values()) clearTimeout(timer)
    this.recent.clear()
  }

  constructor(private readonly send: (task: TaskView) => void) {}

  /** Sends the first change at once, and the last of those that follow within the gap after it. */
  changed(task: TaskView): void {
    if (this.closed) return
    if (task.status === 'done' || task.status === 'cancelled' || task.archivedAt != null) {
      this.removed(task.id)
      this.send(task)
      return
    }
    const open = this.recent.get(task.id)
    if (open) {
      open.latest = task
      return
    }
    this.sendNow(task)
  }

  /** The task is gone, so nothing of it is sent any more. */
  removed(taskId: string): void {
    clearTimeout(this.recent.get(taskId)?.timer)
    this.recent.delete(taskId)
  }

  private sendNow(task: TaskView): void {
    const timer = setTimeout(() => {
      const latest = this.recent.get(task.id)?.latest
      this.recent.delete(task.id)
      if (latest) this.sendNow(latest)
    }, UPDATE_GAP_MS)
    this.recent.set(task.id, { timer, latest: null })
    this.send(task)
  }
}
