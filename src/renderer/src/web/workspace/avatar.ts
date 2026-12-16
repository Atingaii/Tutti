import { useEffect, useEffectEvent, useRef } from 'react'
import { avatarSource, workspaceWrite, type WorkspaceSnapshot, type SocialProvider } from './api'
import { words } from './identity'

export async function thumbnail(file: Blob) {
  if (!['image/jpeg', 'image/webp', 'image/png'].includes(file.type) || file.size > 5 * 1024 * 1024)
    throw Error(words.format)
  const image = await createImageBitmap(file)
  try {
    const canvas = document.createElement('canvas')
    canvas.width = canvas.height = 96
    const context = canvas.getContext('2d')!
    context.fillStyle = getComputedStyle(document.documentElement)
      .getPropertyValue('--bg-app')
      .trim()
    context.fillRect(0, 0, 96, 96)
    const size = Math.min(image.width, image.height)
    context.drawImage(
      image,
      (image.width - size) / 2,
      (image.height - size) / 2,
      size,
      size,
      0,
      0,
      96,
      96,
    )
    for (const quality of [0.9, 0.8, 0.64, 0.5, 0.35]) {
      const data = avatarSource(canvas.toDataURL('image/jpeg', quality))
      if (data) return data
    }
    throw Error(words.format)
  } finally {
    image.close()
  }
}

export async function providerPhoto(
  sessionId: string,
  provider: SocialProvider | 'custom',
  pictureKey?: string,
) {
  const response = await workspaceWrite(
    '/profile/avatar',
    'POST',
    { provider, pictureKey },
    sessionId,
  )
  const image = await response.blob()
  if (provider === 'custom') {
    const text = await new Promise<string>((resolve, reject) => {
      const reader = new FileReader()
      reader.onload = () => resolve(String(reader.result))
      reader.onerror = () => reject(reader.error)
      reader.readAsDataURL(image)
    })
    if (!avatarSource(text)) throw Error(words.imageError)
    return text
  }
  return thumbnail(image)
}

// Run once per eligible link, outside the login path. The server rechecks
// both the binding and the user's choice when the thumbnail arrives.
export function useAutomaticAvatar(snapshot: WorkspaceSnapshot, refresh: () => Promise<void>) {
  const { sessionId, avatarOrigin, identities, account } = snapshot
  const attempted = useRef(new Set<string>())
  const ready = useEffectEvent(refresh)
  const current = useEffectEvent(() => snapshot)
  const eligible = !window.tutti?.workspaceRequest && !avatarOrigin && !account.avatarUrl
  useEffect(() => {
    if (!eligible || !identities?.length) return
    let cancelled = false
    async function importPhoto() {
      for (const { provider, pictureKey } of identities ?? []) {
        if (cancelled) return
        if (!pictureKey || attempted.current.has(pictureKey)) continue
        attempted.current.add(pictureKey)
        const avatarUrl = await providerPhoto(sessionId, provider, pictureKey).catch(
          () => undefined,
        )
        if (!avatarUrl) continue
        const latest = current()
        if (latest.sessionId !== sessionId || latest.account.avatarUrl || latest.avatarOrigin)
          return
        await workspaceWrite(
          '/profile',
          'POST',
          { avatarOrigin: provider, pictureKey, avatarUrl, automatic: true },
          sessionId,
        )
        if (!cancelled) await ready()
        return
      }
    }
    const timer = setTimeout(() => {
      // A competing profile edit wins. Never hold up sign-in for a photo.
      void importPhoto().catch(() => {})
    }, 0)
    return () => {
      cancelled = true
      clearTimeout(timer)
    }
  }, [eligible, identities, sessionId])
}
