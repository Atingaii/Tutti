import { MAX_MESSAGE } from './channel'
import { isResponderStreamId } from './data-lane'
import { findPlaces, type Place } from './places'

const DOWNLOAD_IDLE_MS = 120_000

interface DownloadField {
  place: Place
  expected: number | undefined
  file: boolean
}

export function downloadFields(
  result: Record<string, unknown>,
  method: unknown,
  active: (stream: number) => boolean,
  allowUnsized: boolean,
): { fields: Map<number, DownloadField>; valid: boolean } {
  const fields = new Map<number, DownloadField>()
  let remaining = MAX_MESSAGE
  let valid = true
  const response = result.result as { files?: unknown } | null | undefined
  const exportedFiles =
    method === 'artifacts.export' && Array.isArray(response?.files)
      ? new Set<unknown>(response.files)
      : null
  const places = findPlaces(result, 'result', (value) => {
    const ref = value as Record<string, unknown>
    return (
      typeof ref.$stream === 'number' &&
      (allowUnsized || Object.hasOwn(ref, 'size')) &&
      Object.keys(ref).every((key) => key === '$stream' || key === 'size')
    )
  })
  for (const place of places) {
    const { $stream, size } = place.holder[place.key] as Record<string, unknown>
    if (!isResponderStreamId($stream) || active($stream) || fields.has($stream)) {
      valid = false
      continue
    }
    const expected =
      typeof size === 'number' && Number.isSafeInteger(size) && size >= 0 ? size : undefined
    const file =
      place.key === 'bytes' &&
      ((place.holder === response &&
        (method === 'file.archive' ||
          (expected !== undefined && (method === 'file.read' || method === 'media.read')))) ||
        (expected !== undefined && exportedFiles?.has(place.holder) === true))
    fields.set($stream, { place, expected, file })
    if (expected === undefined && (size !== undefined || !allowUnsized)) valid = false
    if (!file && expected !== undefined) remaining -= expected
  }
  return { fields, valid: valid && remaining >= 0 }
}

export class DownloadIdle {
  private due = 0
  private timer: ReturnType<typeof setTimeout> | undefined

  constructor(private readonly expire: () => void) {}

  progress(): void {
    this.due = Date.now() + DOWNLOAD_IDLE_MS
    this.timer ??= this.schedule(DOWNLOAD_IDLE_MS)
  }

  clear(): void {
    clearTimeout(this.timer)
    this.timer = undefined
  }

  private schedule(delay: number): ReturnType<typeof setTimeout> {
    const timer = setTimeout(() => {
      this.timer = undefined
      const remaining = this.due - Date.now()
      if (remaining > 0) this.timer = this.schedule(remaining)
      else this.expire()
    }, delay)
    if (typeof timer === 'object' && 'unref' in timer && typeof timer.unref === 'function') {
      timer.unref()
    }
    return timer
  }
}
