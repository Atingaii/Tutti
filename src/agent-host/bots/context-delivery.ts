import { createHash } from 'node:crypto'

/** Only fingerprints are retained. This cache is disposable, never a source of work state. */
export interface BotContextBaseline {
  scope: string
  entries: [string, string][]
}

const MAX_ENTRIES = 128

function digest(value: string) {
  return createHash('sha256').update(value).digest('hex')
}

export function isContextBaseline(value: unknown): value is BotContextBaseline {
  if (!value || typeof value !== 'object') return false
  const state = value as Partial<BotContextBaseline>
  const hash = (v: unknown) => typeof v === 'string' && /^[0-9a-f]{64}$/.test(v)
  return (
    hash(state.scope) &&
    Array.isArray(state.entries) &&
    state.entries.length <= MAX_ENTRIES &&
    state.entries.every((pair) => Array.isArray(pair) && pair.length === 2 && pair.every(hash))
  )
}

/** A prompt can be shortened, cancelled, or overtaken by a steer between packing and dispatch. */
export class ContextDelivery {
  private readonly entries: Map<string, string>
  private changed = false
  private cancelled = false

  constructor(
    readonly scope: string,
    private readonly base?: BotContextBaseline,
    reset = false,
  ) {
    this.entries = new Map(!reset && base?.scope === scope ? base.entries : [])
    this.changed = reset && !!base
  }

  seen(id: string, state: string) {
    return this.entries.get(digest(id)) === digest(state)
  }

  known(id: string) {
    return this.entries.has(digest(id))
  }

  note(id: string, state: string) {
    const key = digest(id)
    this.entries.delete(key)
    this.entries.set(key, digest(state))
    this.changed = true
  }

  cancel() {
    this.cancelled = true
  }

  commit(
    scope: string | undefined,
    current: BotContextBaseline | undefined,
  ): BotContextBaseline | undefined {
    if (this.cancelled || !this.changed || scope !== this.scope || this.base !== current) return
    return { scope, entries: [...this.entries].slice(-MAX_ENTRIES) }
  }
}
