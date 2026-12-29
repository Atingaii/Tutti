import { readFile } from 'node:fs/promises'
import { basename } from 'node:path'
import { HostError } from '../errors'
import { writeFileAtomic } from '../storage'

export class BotRecoveryError extends HostError {
  constructor(file: string) {
    super(
      'conflict',
      `Cannot read ${basename(file)}. Bot work is paused. Restore a readable, compatible file and restart Tutti.`,
    )
  }
}

/** Requests, handoffs and pending replies refer to each other. Recover all three before
 * resuming any work. An unreadable file must never become an empty queue at shutdown. */
export class BotRecoveryFiles {
  private failure?: BotRecoveryError
  private readonly present = new Set<string>()

  /** A file we have loaded or written must be cleared when its last record is removed. */
  has(file: string): boolean {
    return this.present.has(file)
  }

  async read<T>(file: string, decode: (data: Record<string, unknown>) => T): Promise<T | null> {
    if (this.failure) throw this.failure
    try {
      const text = await readFile(file, 'utf8').catch((error: NodeJS.ErrnoException) => {
        if (error.code === 'ENOENT') return null
        throw error
      })
      if (text === null) return null
      const data = JSON.parse(text)
      if (!data || data.version !== 1) throw new BotRecoveryError(file)
      this.present.add(file)
      return decode(data)
    } catch {
      // JSON parser errors may contain private message text.
      this.failure ??= new BotRecoveryError(file)
      throw this.failure
    }
  }

  async write(file: string, data: object, compact = false): Promise<void> {
    if (this.failure) throw this.failure
    await writeFileAtomic(file, JSON.stringify(data, null, compact ? 0 : 2) + '\n')
    this.present.add(file)
  }
}

export function ledgerRows<T extends { id: string }>(
  rows: unknown,
  parse: (row: unknown) => T | null,
  known = new Set<string>(),
): T[] {
  if (!Array.isArray(rows)) throw new Error('Invalid ledger')
  return rows.map((raw) => {
    const row = parse(raw)
    if (!row?.id || known.has(row.id)) throw new Error('Invalid ledger entry')
    known.add(row.id)
    return row
  })
}
