import type { CarriedMedia } from '@shared/media'
import { blobOf } from './media-blobs'

interface ImageSize {
  width: number
  height: number
}

/**
 * A picture drawn again as PNG, at `size` or its own pixels: a file by its media URL, which answers
 * CORS so the canvas stays readable, or carried bytes. A new image that never showed draws its
 * first frame, so an animation copies as it starts.
 */
export async function drawnAsPng(source: string | Blob, size: ImageSize | null): Promise<Blob> {
  const src = typeof source === 'string' ? source : URL.createObjectURL(source)
  try {
    const image = new Image()
    image.crossOrigin = 'anonymous'
    image.src = src
    await image.decode()
    const width = Math.max(1, Math.round(size?.width ?? image.naturalWidth))
    const height = Math.max(1, Math.round(size?.height ?? image.naturalHeight))
    const canvas = new OffscreenCanvas(width, height)
    canvas.getContext('2d')!.drawImage(image, 0, 0, width, height)
    return await canvas.convertToBlob({ type: 'image/png' })
  } finally {
    if (typeof source !== 'string') URL.revokeObjectURL(src)
  }
}

async function imageData(url: string): Promise<Blob> {
  const cached = blobOf(url)
  if (cached) return cached
  const response = await fetch(url)
  if (!response.ok) throw new Error(`Image unavailable (HTTP ${response.status})`)
  return response.blob()
}

async function clipboardPng(source: string | CarriedMedia, size: ImageSize | null): Promise<Blob> {
  const blob =
    typeof source === 'string'
      ? await imageData(source)
      : new Blob([source.bytes as Uint8Array<ArrayBuffer>], { type: source.mimeType })
  return blob.type === 'image/png' ? blob : drawnAsPng(blob, size)
}

export async function copyWebImage(
  source: string | CarriedMedia,
  size: ImageSize | null = null,
): Promise<void> {
  if (!navigator.clipboard?.write || typeof ClipboardItem === 'undefined') {
    throw new Error('Image copying is unavailable in this browser')
  }
  // The browser can require the write to start during the click, before loading and drawing finish.
  const png = clipboardPng(source, size)
  await Promise.all([png, navigator.clipboard.write([new ClipboardItem({ 'image/png': png })])])
}
