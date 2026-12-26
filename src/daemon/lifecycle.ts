// Adapted from https://github.com/KettuAI/Kettu/blob/f2dcff00f/src/daemon/run-signals.ts
import type { Logger } from '../main/log'

type Cleanup = () => Promise<void> | void

/** Register resources as they open so a partial startup follows the same shutdown order. */
export class DaemonLifetime {
  readonly stop = new Map<string, Cleanup>()
  readonly services = new Map<string, Cleanup>()
  readonly stores = new Map<string, Cleanup>()
  release?: Cleanup
  private closing: Promise<void> | null = null

  constructor(private readonly log: Logger) {}

  get stopping(): boolean {
    return this.closing !== null
  }

  close(): Promise<void> {
    this.closing ??= this.shutdown()
    return this.closing
  }

  private async shutdown(): Promise<void> {
    this.log.info('Stopping')
    let failed = false
    const finish = async (name: string, run: Cleanup, ms: number): Promise<void> => {
      let timer: NodeJS.Timeout | undefined
      try {
        await Promise.race([
          Promise.resolve().then(run),
          new Promise<never>((_, reject) => {
            timer = setTimeout(() => reject(new Error(`Timed out after ${ms} ms`)), ms)
          }),
        ])
      } catch (error) {
        failed = true
        this.log.error(`Could not stop ${name}`, error)
      } finally {
        clearTimeout(timer)
      }
    }
    // The remote host tells its devices before the agent stops. Allow both shutdown windows.
    await Promise.all(Array.from(this.stop, ([name, stop]) => finish(name, stop, 1_000)))
    await Promise.all(Array.from(this.services, ([name, close]) => finish(name, close, 30_000)))
    await Promise.all(Array.from(this.stores, ([name, flush]) => finish(name, flush, 5_000)))
    if (this.release) await finish('control socket', this.release, 5_000)
    if (failed) throw new Error('The daemon could not finish shutdown. See the daemon log.')
    this.log.info('Stopped')
  }
}

const SIGNAL_CODES = { SIGINT: 130, SIGTERM: 143, SIGHUP: 129 } as const

export async function runUntilStopped(
  start: (signal: AbortSignal) => Promise<{ stop(): Promise<void> }>,
): Promise<number> {
  const controller = new AbortController()
  let interruptedAt = 0
  const interrupt = (signal: keyof typeof SIGNAL_CODES): void => {
    if (!controller.signal.aborted) {
      interruptedAt = performance.now()
      controller.abort()
    } else if (signal !== 'SIGHUP' && performance.now() - interruptedAt >= 1_000) {
      // A terminal and its wrapper can deliver the first signal twice.
      process.exit(SIGNAL_CODES[signal])
    }
  }
  const signals = Object.keys(SIGNAL_CODES) as (keyof typeof SIGNAL_CODES)[]
  for (const signal of signals) process.on(signal, interrupt)
  try {
    const daemon = await start(controller.signal)
    if (!controller.signal.aborted) {
      await new Promise<void>((resolve) => {
        controller.signal.addEventListener('abort', () => resolve(), { once: true })
      })
    }
    await daemon.stop()
    return 0
  } catch (error) {
    if (controller.signal.aborted && error === controller.signal.reason) return 0
    throw error
  } finally {
    for (const signal of signals) process.off(signal, interrupt)
  }
}
