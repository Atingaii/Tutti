/** A late reply is unclaimed, so the receiver can close any port it carries. */
export function requestPort<T>(
  waiting: Map<number, (value: T | null) => void>,
  id: number,
  send: () => void,
  signal?: AbortSignal,
): Promise<T | null> {
  return new Promise((resolve, reject) => {
    const cancel = () => finish(null)
    const finish = (value: T | null): void => {
      waiting.delete(id)
      signal?.removeEventListener('abort', cancel)
      resolve(value)
    }
    if (signal?.aborted) return resolve(null)
    waiting.set(id, finish)
    signal?.addEventListener('abort', cancel, { once: true })
    try {
      send()
    } catch (error) {
      waiting.delete(id)
      signal?.removeEventListener('abort', cancel)
      reject(error)
    }
  })
}
