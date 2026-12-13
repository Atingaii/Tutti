import { readFile } from 'node:fs/promises'
import path from 'node:path'
import {
  UPDATE_RESUME_FILE,
  UPDATE_RESUME_MAX_SESSIONS,
  type UpdateResumeFile,
  type UpdateResumeSession,
} from '@shared/update-resume'
import { writeFileAtomic } from '../main/json-file'
import { callControl, type DaemonBusyWorkReport } from './control'

/** Unknown capabilities, terminal jobs and non-resumable turns always block replacement. */
export function workspaceRestartSessions(
  work: DaemonBusyWorkReport,
  allowResume: boolean,
): UpdateResumeSession[] | null {
  if (work.incomplete || work.terminals.length) return null
  if (work.sessions.length === 0) return []
  if (
    !allowResume ||
    work.incomplete !== false ||
    work.sessions.length > UPDATE_RESUME_MAX_SESSIONS
  )
    return null
  const sessions: UpdateResumeSession[] = []
  for (const { sessionId, turnStartedAt, background, canResumeAfterUpdate } of work.sessions) {
    if (
      canResumeAfterUpdate !== true ||
      background ||
      !turnStartedAt ||
      !Number.isSafeInteger(turnStartedAt)
    )
      return null
    sessions.push({ sessionId, startedAt: turnStartedAt, waitingForUser: false })
  }
  return sessions
}

export async function workspaceRestartPlan(socket: string, allowResume: boolean) {
  const status = await callControl(socket, 'status', undefined, 5000)
  if (
    !status.service ||
    status.stopping ||
    status.hosts.agent.state !== 'ready' ||
    status.hosts.remote.state !== 'ready' ||
    !['idle', 'ready'].includes(status.hosts.terminal.state) ||
    status.relay?.state !== 'on' ||
    !status.relay.relays.some((relay) => relay.connection.state === 'connected')
  ) {
    return null
  }
  // Older services return empty lists after two seconds without a reply.
  const work = await callControl(socket, 'busy.get', {}, 1750)
  const sessions = workspaceRestartSessions(work, allowResume)
  return sessions && { pid: status.pid, sessions }
}

/** Called under the install lock, after loading the new unit and immediately before restart. */
export async function prepareWorkspaceRestart(
  socket: string,
  data: string,
  pid: number,
  target: number | null,
): Promise<boolean> {
  const plan = await workspaceRestartPlan(socket, target !== null)
  if (!plan || plan.pid !== pid) return false
  if (!plan.sessions.length) return true
  // Never cut short a new turn that arrived after the two readiness samples.
  if (plan.sessions.some((item) => !item.startedAt || Date.now() - item.startedAt < 30_000))
    return false
  const trust = await readFile(path.join(data, '..', 'update-trust'), 'utf8')
  const fromVersion = trust.trim().split('\n')[1]
  if (
    !target ||
    !Number.isSafeInteger(target) ||
    !/^[1-9]\d{0,14}$/.test(fromVersion) ||
    Number(fromVersion) >= target
  )
    return false
  const payload: UpdateResumeFile = {
    version: 1,
    createdAt: Date.now(),
    fromVersion,
    workspaceRevision: target,
    sessions: plan.sessions,
  }
  await writeFileAtomic(path.join(data, UPDATE_RESUME_FILE), JSON.stringify(payload), 0o600)
  return true
}
