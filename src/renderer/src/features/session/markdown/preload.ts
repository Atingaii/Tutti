import { useEffect, useSyncExternalStore } from 'react'

// Many virtual rows can mount at once. Share the work and allow one delayed
// retry per outage instead of starting another request from every new row.
const RETRY_MS = 1500

function deferredRenderer<T extends { default: unknown }>(fetch: () => Promise<T>) {
  let loading: Promise<T> | null = null
  let loaded: T['default'] | null = null
  let settled = false
  let retry: ReturnType<typeof setTimeout> | undefined
  let failed = false
  const listeners = new Set<() => void>()

  function settle(): void {
    settled = true
    for (const listener of listeners) listener()
  }

  function load(): Promise<T> {
    loading ??= fetch()
      .then((module) => {
        loaded = module.default
        clearTimeout(retry)
        if (typeof window !== 'undefined') window.removeEventListener('online', reconnect)
        settle()
        return module
      })
      .catch((error: unknown) => {
        loading = null
        if (typeof window !== 'undefined') {
          window.addEventListener('online', reconnect, { once: true })
          if (!failed)
            retry = setTimeout(() => {
              if (listeners.size) void load().catch(() => {})
              else failed = false
            }, RETRY_MS)
        }
        failed = true
        settle()
        throw error
      })
    return loading
  }

  function reconnect(): void {
    clearTimeout(retry)
    failed = false
    preload()
  }

  function preload(): void {
    if (!failed) void load().catch(() => {})
  }

  function subscribe(listener: () => void): () => void {
    listeners.add(listener)
    return () => listeners.delete(listener)
  }

  const current = (): T['default'] | null => loaded
  function useRenderer() {
    const component = useSyncExternalStore(subscribe, current)
    useEffect(preload, [])
    return component
  }

  function useSettled() {
    return useSyncExternalStore(subscribe, () => settled)
  }
  return { current, load, preload, useRenderer, useSettled }
}

const markdown = deferredRenderer(() => import('./markdown-impl'))
const sent = deferredRenderer(async () => {
  // The sent-message renderer imports the same Markdown implementation.
  await markdown.load()
  return import('../entries/sent-markdown')
})

export const loadMarkdown = markdown.load
export const loadedMarkdown = markdown.current
export const useLoadedMarkdown = markdown.useRenderer
export const useSentMarkdown = sent.useRenderer
export const preloadRenderers = markdown.preload
export const useRenderersReady = markdown.useSettled

/** Load the shared implementation and then the sent-message extension while idle. */
export function preloadWhenIdle(): void {
  if (typeof requestIdleCallback === 'function') requestIdleCallback(sent.preload)
  else setTimeout(sent.preload, 1)
}
