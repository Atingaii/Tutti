import { productIcon } from '@renderer/lib/product'

// Keep the same status node across session lookup and both React roots. A fast
// start never paints it, even if the host has already answered before mount.
export function workspaceStartup(root: HTMLElement, label: string) {
  const cover = document.createElement('main')
  cover.className = 'workspace-startup'
  const mark = document.createElement('img')
  mark.alt = ''
  mark.className = 'motion-safe:animate-pulse'
  mark.src = productIcon
  const status = document.createElement('p')
  status.setAttribute('role', 'status')
  const actions = document.createElement('div')
  cover.append(mark, status, actions)
  let delayed: number | undefined
  function show() {
    if (delayed !== undefined) return
    status.textContent = label
    delayed = window.setTimeout(() => {
      root.inert = true
      root.before(cover)
    }, 180)
  }
  function hide() {
    window.clearTimeout(delayed)
    delayed = undefined
    if (cover.isConnected) root.inert = false
    cover.remove()
  }
  show()
  return {
    show,
    hide,
    actions,
    setLabel(text: string) {
      status.textContent = text
    },
  }
}

export type WorkspaceStartup = ReturnType<typeof workspaceStartup>
