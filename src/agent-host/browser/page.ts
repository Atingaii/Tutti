import type { BrowserNotice, PageSize } from '@shared/browser'
import { workspacePageUrl, type BrowserAction } from '@shared/browser-workspace'
import type { CdpMessageListener, CdpTarget } from '../../main/browser/transport'
import { dispatchMouse } from '../../main/browser/ego/pointer'
import { keyDefinition, pressKeyInPage } from '../../main/browser/ego/keyboard'
import type { Chromium } from './chromium'

type PageEvents = {
  changed: () => void
  frame: () => void
  closed: () => void
  allowed: (url: string, document: boolean) => Promise<boolean>
  popup: (url: string) => void
  dialog: (type: string, accepted: boolean) => void
}

export class Page implements CdpTarget {
  url = ''
  title = ''
  loading = false
  back = false
  forward = false
  notice: BrowserNotice | null = null
  viewport: PageSize | null = null
  width = 1200
  height = 800
  private readonly listeners = new Set<CdpMessageListener>()
  private readonly detach: () => void
  private destroyed = false
  private casting = false
  private release?: NodeJS.Timeout
  private ack?: NodeJS.Timeout
  private readonly pendingAcks: number[] = []
  private sequence = 0
  private historyRevision = 0
  frame?: { seq: number; tab: string; jpeg: string }
  constructor(
    readonly browser: Chromium,
    readonly id: string,
    private session: string,
    private events: PageEvents,
  ) {
    browser.attachFrame(id, id)
    this.detach = browser.listen(session, (method, params) => {
      for (const listener of this.listeners) listener(method, params)
      this.event(method, params)
    })
  }
  async enable() {
    await this.sendCommand('Page.enable')
    await this.sendCommand('Page.setInterceptFileChooserDialog', { enabled: true })
    await this.sendCommand('Network.enable')
    await this.sendCommand('Network.setBypassServiceWorker', { bypass: true })
    await this.sendCommand('Fetch.enable', {
      patterns: [{ urlPattern: '*', requestStage: 'Request' }],
    })
    await this.resize(this.width, this.height, null)
  }
  getURL() {
    return this.url || 'about:blank'
  }
  getTitle() {
    return this.title
  }
  isCrashed() {
    return this.notice?.kind === 'crashed'
  }
  isDestroyed() {
    return this.destroyed
  }
  onMessage(listener: CdpMessageListener) {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }
  sendCommand<T = unknown>(method: string, params: Record<string, unknown> = {}) {
    return this.browser.send<T>(
      method,
      params,
      this.session,
      method === 'Page.navigate' ? 150000 : 15000,
    )
  }
  private event(method: string, p: Record<string, unknown>) {
    switch (method) {
      case 'Page.screencastFrame': {
        // Keep the last paint in each burst, including a caret or the final edit of a form.
        if (typeof p.sessionId !== 'number') return
        const ack = (sessionId: number) =>
          void this.sendCommand('Page.screencastFrameAck', { sessionId }).catch(() => {})
        if (!this.casting) {
          ack(p.sessionId)
          return
        }
        this.pendingAcks.push(p.sessionId)
        if (typeof p.data === 'string' && p.data.length <= 2_000_000)
          this.frame = { tab: this.id, seq: ++this.sequence, jpeg: p.data }
        this.ack ??= setTimeout(() => {
          this.ack = undefined
          for (const id of this.pendingAcks.splice(0)) ack(id)
          if (this.casting) this.events.frame()
        }, 95)
        return
      }
      case 'Fetch.requestPaused': {
        const request = p.request as { url: string }
        void this.events
          .allowed(request.url, p.resourceType === 'Document')
          .catch(() => false)
          .then((ok) =>
            this.sendCommand(ok ? 'Fetch.continueRequest' : 'Fetch.failRequest', {
              requestId: p.requestId,
              ...(ok ? {} : { errorReason: 'BlockedByClient' }),
            }),
          )
          .catch(() => {})
        return
      }
      case 'Page.javascriptDialogOpening': {
        const accept = p.type === 'beforeunload'
        this.events.dialog(String(p.type), accept)
        void this.sendCommand('Page.handleJavaScriptDialog', { accept }).catch(() => {})
        return
      }
      case 'Page.windowOpen':
        if (workspacePageUrl(p.url)) this.events.popup(p.url)
        return
      case 'Inspector.targetCrashed':
        this.notice = { kind: 'crashed' }
        this.loading = false
        break
      case 'Inspector.detached':
        this.events.closed()
        return
      case 'Page.frameAttached':
        if (typeof p.frameId === 'string') this.browser.attachFrame(this.id, p.frameId)
        return
      case 'Page.frameDetached':
        if (typeof p.frameId === 'string') this.browser.detachFrame(this.id, p.frameId)
        return
      case 'Page.frameNavigated': {
        const frame = p.frame as { url: string; parentId?: string }
        if (frame.parentId) return
        this.historyRevision++
        if (workspacePageUrl(frame.url)) {
          this.url = frame.url
          this.notice = null
        }
        this.loading = true
        break
      }
      case 'Page.navigatedWithinDocument':
      case 'Page.loadEventFired':
      case 'Page.frameStoppedLoading':
        void this.refresh().catch(() => {})
        return
      default:
        return
    }
    this.events.changed()
  }
  async refresh() {
    const revision = ++this.historyRevision
    const { currentIndex, entries } = await this.history()
    if (this.destroyed || this.historyRevision !== revision) return
    const entry = entries[currentIndex]
    if (entry && workspacePageUrl(entry.url)) {
      this.url = entry.url
      this.title = entry.title.slice(0, 512)
    }
    this.back = currentIndex > 0
    this.forward = currentIndex < entries.length - 1
    this.loading = false
    this.events.changed()
  }
  private history() {
    return this.sendCommand<{
      currentIndex: number
      entries: { id: number; url: string; title: string }[]
    }>('Page.getNavigationHistory')
  }
  async travel(direction: number) {
    const { currentIndex, entries } = await this.history()
    const entry = entries[currentIndex + direction]
    if (entry) await this.sendCommand('Page.navigateToHistoryEntry', { entryId: entry.id })
  }
  async open(url: string) {
    const before = ++this.historyRevision
    this.loading = true
    this.notice = null
    this.events.changed()
    try {
      const result = await this.sendCommand<{ errorText?: string; isDownload?: boolean }>(
        'Page.navigate',
        { url },
      )
      if (result.isDownload) {
        this.notice = { kind: 'download-blocked' }
        return
      }
      if (result.errorText) throw new Error(result.errorText)
      if (this.historyRevision === before) this.url = url
    } finally {
      this.loading = false
      this.events.changed()
    }
  }
  async resize(width: number, height: number, viewport: PageSize | null) {
    await this.sendCommand('Emulation.setDeviceMetricsOverride', {
      width,
      height,
      deviceScaleFactor: 1,
      mobile: !!viewport?.mobile,
    })
    this.width = width
    this.height = height
    this.viewport = viewport
    this.events.changed()
  }
  async watch() {
    clearTimeout(this.release)
    this.release = setTimeout(() => this.stopWatching(), 4500)
    if (this.casting) return
    this.casting = true
    try {
      await this.sendCommand('Page.startScreencast', {
        format: 'jpeg',
        quality: 75,
        maxWidth: 1440,
        maxHeight: 1080,
      })
    } catch (e) {
      this.casting = false
      throw e
    }
  }
  stopWatching() {
    clearTimeout(this.release)
    this.frame = undefined
    if (!this.casting) return
    this.casting = false
    void this.sendCommand('Page.stopScreencast').catch(() => {})
  }
  async input(a: BrowserAction) {
    if (a.kind === 'text') return this.sendCommand('Input.insertText', { text: a.text })
    if (a.kind === 'key') {
      const { vk, code, text } = keyDefinition(a.key)
      return pressKeyInPage((params) => this.sendCommand('Input.dispatchKeyEvent', params), {
        key: a.key,
        windowsVirtualKeyCode: vk,
        code,
        text,
        modifiers: a.modifiers,
      })
    }
    if ('x' in a) {
      const point = { x: a.x * this.width, y: a.y * this.height }
      const send = (m: string, p: Record<string, unknown>) => this.sendCommand(m, p)
      if (a.kind === 'wheel')
        return dispatchMouse(send, point, 'mouseWheel', { deltaX: a.dx, deltaY: a.dy })
      return dispatchMouse(
        send,
        point,
        a.kind === 'move' ? 'mouseMoved' : a.kind === 'down' ? 'mousePressed' : 'mouseReleased',
        {
          buttons: a.buttons,
          button: a.kind === 'move' && !a.buttons ? 'none' : 'left',
          clickCount: a.clicks,
        },
      )
    }
  }
  destroy() {
    if (this.destroyed) return
    this.destroyed = true
    this.stopWatching()
    clearTimeout(this.ack)
    this.browser.forgetTab(this.id)
    this.detach()
    this.listeners.clear()
    void this.browser.send('Target.closeTarget', { targetId: this.id }).catch(() => {})
  }
}
