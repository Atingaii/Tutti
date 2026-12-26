/** Concurrent readers share one host request. A change during that read invalidates
 * the snapshot and requires a fresh read before any waiting caller can continue. */
export function hostListLoader<T>(
  read: (hostId: string | null) => Promise<T>,
  publish: (key: string, items: T) => void,
) {
  const pending = new Map<string, Promise<void>>()
  const invalidated = new Set<string>()
  return (hostId: string | null, options?: { refresh: boolean }): Promise<void> => {
    const key = hostId ?? ''
    const running = pending.get(key)
    if (running) {
      if (options?.refresh) invalidated.add(key)
      return running
    }

    const load = async (): Promise<void> => {
      try {
        do {
          invalidated.delete(key)
          const items = await read(hostId)
          if (!invalidated.has(key)) publish(key, items)
        } while (invalidated.has(key))
      } finally {
        pending.delete(key)
        invalidated.delete(key)
      }
    }
    const result = load()
    pending.set(key, result)
    return result
  }
}
