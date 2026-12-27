import { PortRequestError } from '@shared/port-rpc'

export async function withSendDeadline(
  timeoutMs: number,
  message: string,
  send: (signal?: AbortSignal) => Promise<void>,
): Promise<void> {
  if (timeoutMs <= 0) return send()
  const controller = new AbortController()
  let timer: ReturnType<typeof setTimeout> | undefined
  const deadline = new Promise<never>((_, reject) => {
    timer = setTimeout(() => {
      const error = new PortRequestError({ code: 'timeout', message })
      reject(error)
      controller.abort(error)
    }, timeoutMs)
    timer.unref()
  })
  try {
    await Promise.race([deadline, send(controller.signal)])
  } finally {
    clearTimeout(timer)
  }
}
