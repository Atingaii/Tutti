import { createHash } from 'node:crypto'
import { realpath, stat } from 'node:fs/promises'
import path from 'node:path'
import { BOT_BRIEF_SECTIONS, type BotItem } from '@shared/bot-items'
import type { BotRequest } from '@shared/bots'
import type { Routine, RoutineRun, Schedule } from '@shared/routines'
import { t } from '../i18n'

export const FOLLOW_UP_UNCHANGED = 'TUTTI_NO_MATERIAL_CHANGE'

export interface FollowUpObservation {
  fingerprint: string
  output: string
  needsAttention: boolean
}

function scheduleKey(schedule: Schedule): string {
  // An interval's anchor is assigned when the proposal is opened, so replay ignores it.
  if (schedule.kind === 'every') return JSON.stringify({ kind: 'every', minutes: schedule.minutes })
  if (schedule.kind === 'weekly') {
    return JSON.stringify({ ...schedule, days: [...schedule.days].sort((a, b) => a - b) })
  }
  return JSON.stringify(schedule)
}

export function sameFollowUp(a: Routine, b: Routine): boolean {
  const left = a.followUp
  const right = b.followUp
  return (
    !!left &&
    !!right &&
    left.botId === right.botId &&
    left.sessionId === right.sessionId &&
    left.messageId === right.messageId &&
    left.itemId === right.itemId &&
    left.projectPath === right.projectPath &&
    left.purpose === right.purpose &&
    left.check.kind === right.check.kind &&
    (left.check.kind !== 'file' ||
      (right.check.kind === 'file' && left.check.path === right.check.path)) &&
    scheduleKey(a.trigger.schedule) === scheduleKey(b.trigger.schedule)
  )
}

export function reportsFollowUp(routine: Routine, run: RoutineRun): boolean {
  const policy = routine.reportMode ?? 'changes'
  if (run.status === 'failed' || run.status === 'timed_out') return policy !== 'never'
  if (run.status !== 'succeeded') return false
  return policy === 'always' || (policy === 'changes' && run.completion !== 'no-material-change')
}

function observation(output: string, needsAttention = false, key = output): FollowUpObservation {
  return {
    fingerprint: createHash('sha256').update(key).digest('hex'),
    output,
    needsAttention,
  }
}

export function observeItem(
  item: BotItem,
  requests: readonly BotRequest[],
  now: number,
): FollowUpObservation {
  const work = [...requests].sort((a, b) => a.id.localeCompare(b.id))
  const questions = item.decisions.filter(
    (decision) =>
      decision.state === 'pending' &&
      (decision.expiresAt ?? Infinity) > now &&
      (!decision.requestId || work.some((request) => request.id === decision.requestId)),
  )
  const lines = [
    item.title,
    ...BOT_BRIEF_SECTIONS.flatMap((section) =>
      item.manual[section] ? [item.manual[section]!] : [],
    ),
    ...questions.map((question) => question.text),
    ...work.map((request) => {
      const detail = request.error ?? request.summary
      return `${request.title} [${request.taskControl ?? request.status}]${detail ? `\n${detail.slice(0, 2_000)}` : ''}`
    }),
  ]
  return observation(
    lines.join('\n\n'),
    questions.length > 0 ||
      work.some((request) => request.status === 'failed' || request.status === 'waiting_user'),
  )
}

export async function observeFile(root: string, file: string): Promise<FollowUpObservation> {
  const canonicalRoot = await realpath(root)
  const requested = path.resolve(canonicalRoot, file)
  const canonicalFile = await realpath(requested).catch((error: NodeJS.ErrnoException) => {
    if (error.code === 'ENOENT') return null
    throw error
  })
  if (canonicalFile === null) {
    return observation(t('routines.followUpFileMissing', { file }), false, JSON.stringify([file]))
  }
  const relative = path.relative(canonicalRoot, canonicalFile)
  if (
    !relative ||
    relative === '..' ||
    relative.startsWith(`..${path.sep}`) ||
    path.isAbsolute(relative)
  ) {
    throw new Error('The observed file is outside the approved workspace.')
  }
  const info = await stat(canonicalFile)
  if (!info.isFile()) throw new Error('The observed path is no longer a file.')
  const modified = info.mtime.toISOString()
  return observation(
    t('routines.followUpFileStatus', { file, size: info.size, modified }),
    false,
    JSON.stringify([file, info.size, modified]),
  )
}
