// The messages clients sent with a `requestId`, so one whose answer was lost runs once however
// often it is sent again: over a dropped connection, and after this host restarts.

import path from 'node:path'
import { HostError } from './errors'
import { JsonFile, type LogFn } from './storage'

/** A draft waits in its composer for days before it is sent again. */
export const SENDS_KEPT_MS = 7 * 24 * 60 * 60_000
export const SENDS_KEPT_MAX = 2_000

const SENDS_VERSION = 1
const ID_CHARS = 512

/** What a send answered that its repeat answers too: an id, or null for a send that has none. */
export type SendAnswer = string | null

interface SentRecord {
  /** What the send was to: a session, a Bot or a task. */
  scope: string
  id: string
  answer: SendAnswer
  binding?: string
  pending?: true
  at: number
}

export interface SendsFile {
  version: 1
  sends: SentRecord[]
}

function isSentRecord(value: unknown): value is SentRecord {
  if (typeof value !== 'object' || value === null) return false
  const { scope, id, answer, at, binding, pending } = value as Record<string, unknown>
  return (
    typeof scope === 'string' &&
    typeof id === 'string' &&
    scope.length <= ID_CHARS &&
    id.length <= ID_CHARS &&
    (answer === null || typeof answer === 'string') &&
    (binding === undefined || (typeof binding === 'string' && /^[a-f0-9]{64}$/.test(binding))) &&
    (pending === undefined ||
      (pending === true && typeof binding === 'string' && answer === null)) &&
    typeof at === 'number' &&
    Number.isFinite(at)
  )
}

export function parseSendsFile(data: Record<string, unknown>): SendsFile | string {
  if (!Array.isArray(data.sends)) return 'sends is not a list'
  return { version: 1, sends: data.sends.filter(isSentRecord) }
}

export function sendsFile(userDataPath: string, log: LogFn): JsonFile<SendsFile> {
  return new JsonFile<SendsFile>({
    file: path.join(userDataPath, 'state', 'sends.json'),
    version: SENDS_VERSION,
    migrations: {},
    parse: parseSendsFile,
    empty: () => ({ version: 1, sends: [] }),
    log,
    // After the 2 s the sessions wait for: a crash between must not leave a message known as sent
    // whose queue entry was lost.
    debounceMs: 3_000,
    compact: true,
  })
}

const keyOf = (scope: string, id: string): string => JSON.stringify([scope, id])

export class Sends {
  private readonly running = new Map<string, { result: Promise<SendAnswer>; binding?: string }>()
  /** The oldest first. */
  private readonly sent = new Map<string, SentRecord>()

  constructor(
    private readonly file: JsonFile<SendsFile> | null,
    private readonly now: () => number = Date.now,
  ) {}

  async load(): Promise<void> {
    if (!this.file) return
    for (const record of (await this.file.load()).sends) {
      this.sent.set(keyOf(record.scope, record.id), record)
    }
    this.prune()
  }

  async flush(): Promise<void> {
    await this.file?.flush()
  }

  /**
   * Runs `send` unless one with its id ran or runs, whose answer it then gets. A send that failed
   * is not kept: the next with its id runs.
   */
  async once(
    scope: string,
    id: string | undefined,
    send: () => Promise<SendAnswer>,
    binding?: string,
    checkpoint?: (answer: SendAnswer) => Promise<void>,
  ): Promise<SendAnswer> {
    if (id === undefined) return send()
    const key = keyOf(scope, id)
    this.prune()
    const before = this.sent.get(key)
    const running = this.running.get(key)
    const existing = before ?? running
    if (existing && binding !== existing.binding)
      throw new HostError('conflict', 'This message id was used for another delivery.')
    if (running) return running.result
    if (before?.pending)
      throw new HostError(
        'conflict',
        'The host restarted during delivery. Check this conversation before sending again.',
      )
    if (before) return before.answer
    const run = this.deliver(key, scope, id, send, binding, checkpoint)
    this.running.set(key, { result: run, binding })
    try {
      return await run
    } finally {
      this.running.delete(key)
    }
  }

  /** Only payload-bound sends have an effect that must be fenced across host restarts.
   * The event body stays in the session store. This ledger contains no prompt text. */
  private async deliver(
    key: string,
    scope: string,
    id: string,
    send: () => Promise<SendAnswer>,
    binding?: string,
    checkpoint?: (answer: SendAnswer) => Promise<void>,
  ): Promise<SendAnswer> {
    if (binding) {
      this.sent.set(key, { scope, id, binding, answer: null, at: this.now(), pending: true })
      this.save()
      if (this.file && !(await this.file.flushWritten())) {
        this.sent.delete(key)
        this.save()
        throw new HostError(
          'unavailable',
          'Could not save this message before delivery. Try again.',
        )
      }
    }
    let answer: SendAnswer
    try {
      answer = await send()
    } catch (error) {
      if (binding) {
        this.sent.delete(key)
        this.save()
        await this.file?.flush()
      }
      throw error
    }
    if (checkpoint) await checkpoint(answer)
    if (binding) this.sent.delete(key)
    this.sent.set(key, { scope, id, answer, ...(binding ? { binding } : {}), at: this.now() })
    this.prune()
    this.save()
    if (binding && this.file && !(await this.file.flushWritten()))
      throw new HostError(
        'unavailable',
        'The delivery receipt is unconfirmed. Check the conversation before sending again.',
      )
    return answer
  }

  /**
   * `once` for a send that answers more than an id: a repeat's answer is made anew by `again`.
   * Where `kept` says that what the send made is gone, the repeat runs.
   */
  async onceFor<T>(
    scope: string,
    id: string | undefined,
    send: () => Promise<T>,
    again: (answer: SendAnswer) => T | Promise<T>,
    answerOf: (result: T) => SendAnswer = () => null,
    kept: (answer: SendAnswer) => boolean = () => true,
    binding?: string,
    checkpoint?: (answer: SendAnswer) => Promise<void>,
  ): Promise<T> {
    const before = id === undefined ? undefined : this.sent.get(keyOf(scope, id))
    if (before && !before.pending && !kept(before.answer)) this.sent.delete(keyOf(scope, id!))
    let made: { result: T } | undefined
    const answer = await this.once(
      scope,
      id,
      async () => {
        made = { result: await send() }
        return answerOf(made.result)
      },
      binding,
      checkpoint,
    )
    return made ? made.result : again(answer)
  }

  /** `once` for a send whose answer, a small plain value, its repeat gets as it was. */
  onceSame<T>(
    scope: string,
    id: string | undefined,
    send: () => Promise<T>,
    binding?: string,
  ): Promise<T> {
    const again = (answer: SendAnswer): T => JSON.parse(answer!) as T
    return this.onceFor(
      scope,
      id,
      send,
      again,
      (result) => JSON.stringify(result),
      undefined,
      binding,
    )
  }

  /** `once` for a send that answers nothing. */
  async onceVoid(
    scope: string,
    id: string | undefined,
    send: () => Promise<unknown>,
    binding?: string,
    checkpoint?: () => Promise<void>,
  ): Promise<void> {
    await this.once(
      scope,
      id,
      async () => {
        await send()
        return null
      },
      binding,
      checkpoint,
    )
  }

  /** Whether the send ran, once one that runs now is through. */
  async ran(scope: string, id: string): Promise<boolean> {
    const key = keyOf(scope, id)
    this.prune()
    const before = this.sent.get(key)
    if (before && !before.pending) return true
    const running = this.running.get(key)?.result
    return running
      ? running.then(
          () => true,
          () => false,
        )
      : false
  }

  /**
   * Bounded status check for `sessions.checkSend`: settles quickly with `{ sent: false, pending: true }`
   * when an in-flight send stays wedged past `waitMs` instead of hanging until the RPC timeout.
   */
  async check(
    scope: string,
    id: string,
    waitMs = 2_000,
  ): Promise<{ sent: boolean; pending?: true }> {
    const key = keyOf(scope, id)
    this.prune()
    const before = this.sent.get(key)
    if (before && !before.pending) return { sent: true }
    const running = this.running.get(key)?.result
    if (!running) return before?.pending ? { sent: false, pending: true } : { sent: false }
    let timer: ReturnType<typeof setTimeout> | undefined
    try {
      return await Promise.race([
        running.then(
          () => ({ sent: true }),
          () => ({ sent: false }),
        ),
        new Promise<{ sent: false; pending: true }>((resolve) => {
          timer = setTimeout(() => resolve({ sent: false, pending: true }), waitMs)
          timer.unref?.()
        }),
      ])
    } finally {
      if (timer !== undefined) clearTimeout(timer)
    }
  }

  /** What the sends were to is gone. */
  forget(scope: string): void {
    let changed = false
    for (const [key, record] of this.sent) {
      if (record.scope === scope) changed = this.sent.delete(key) || changed
    }
    if (changed) this.save()
  }

  private prune(): void {
    const oldest = this.now() - SENDS_KEPT_MS
    for (const [key, record] of this.sent) {
      if (record.at >= oldest && this.sent.size <= SENDS_KEPT_MAX) break
      if (!this.running.has(key)) this.sent.delete(key)
    }
  }

  private save(): void {
    this.file?.save({ version: 1, sends: [...this.sent.values()] })
  }
}
