import {
  PAGE_SIZES,
  sessionBrowserTabsOf,
  type BrowserCallRequest,
  type BrowserState,
  type PageSize,
  type SessionBrowserTab,
} from '@shared/browser'
import { workspacePageUrl, type BrowserAction, type BrowserUpdate } from '@shared/browser-workspace'
import {
  BrowserOrigins,
  BrowserOriginStore,
  type BrowserOriginsDeps,
} from '../../main/browser/origins'

import { TabStrip, IDLE_TAB_RELEASE_MS } from '../../main/browser/tabs'
import { BrowserTools, type BrowserToolsDeps } from '../../main/browser/tools'
import type { NavigateResult } from '../../main/browser/views'
import { Chromium } from './chromium'
import { Page } from './page'

interface Hooks
  extends
    Pick<BrowserOriginsDeps, 'asked' | 'settled'>,
    Pick<BrowserToolsDeps, 'waiting' | 'handedBack'> {
  tabs: (id: string, tabs: SessionBrowserTab[]) => void
  ports: () => number[]
}

let revision = Date.now() * 100
class Space {
  strip = new TabStrip()
  context?: Promise<{ browser: Chromium; browserContextId: string }>
  version = ++revision
  last = Date.now()
  driving = false
  watching = new Set<() => void>()
  waits = new Map<number, (on: boolean) => void>()
  approvals = new Map<string, Promise<boolean>>()
  constructor(readonly id: string) {}
  wake() {
    for (const done of this.watching) done()
  }
  async wait() {
    if (this.watching.size >= 8) throw new Error('Too many browser viewers')
    await new Promise<void>((resolve) => {
      const done = () => {
        clearTimeout(timer)
        this.watching.delete(done)
        resolve()
      }
      const timer = setTimeout(done, 1400)
      this.watching.add(done)
    })
  }
}

export class WorkspaceBrowser {
  private readonly spaces = new Map<string, Space>()
  private readonly pages = new Map<string, Page>()
  private readonly origins: BrowserOrigins
  readonly tools: BrowserTools
  private launching?: Promise<Chromium>
  private browser?: Chromium
  private launchingPages = 0
  private readonly timer: NodeJS.Timeout
  private disposed = false

  static async create(dir: string, hooks: Hooks) {
    return new WorkspaceBrowser(await BrowserOriginStore.load(dir), hooks)
  }
  private constructor(
    store: BrowserOriginStore,
    private hooks: Hooks,
  ) {
    this.origins = new BrowserOrigins(store, {
      asked: hooks.asked,
      settled: hooks.settled,
      changed: (id) => this.changed(id),
    })
    this.tools = new BrowserTools({
      views: this,
      waiting: hooks.waiting,
      handedBack: hooks.handedBack,
      controlChanged: (id) => this.changed(id),
      opened: (id) => this.changed(id),
      log: () => {},
    })
    this.timer = setInterval(() => this.sweep(), 30000)
    this.timer.unref()
  }
  private space(id: string) {
    if (this.disposed) throw new Error('Browser stopped')
    let s = this.spaces.get(id)
    if (!s) {
      s = new Space(id)
      this.spaces.set(id, s)
    }
    s.last = Date.now()
    return s
  }
  private sweep() {
    for (const s of this.spaces.values())
      if (
        !this.tools.controls.holdsInput(s.id) &&
        !s.watching.size &&
        Date.now() - s.last > IDLE_TAB_RELEASE_MS
      )
        this.close(s)
    if (!this.pages.size && !this.launchingPages) this.browser?.close()
  }
  sites(remove?: { projectPath: string; origin: string }) {
    if (remove) this.origins.removeAllowedSite(remove.projectPath, remove.origin)
    return this.origins.allowedSites()
  }
  async dispose() {
    this.disposed = true
    clearInterval(this.timer)
    for (const s of this.spaces.values()) this.close(s)
    this.browser?.close()
    await this.origins.flush()
  }
  private launch() {
    if (!this.launching)
      this.launching = Chromium.launch((browser) => {
        if (this.browser !== browser) return
        this.browser = undefined
        this.launching = undefined
        for (const s of this.spaces.values()) this.close(s)
      })
        .then((browser) => {
          if (this.disposed) {
            browser.close()
            throw new Error('Browser stopped')
          }
          this.browser = browser
          return browser
        })
        .catch((e) => {
          this.launching = undefined
          throw e
        })
    return this.launching
  }
  private async context() {
    const browser = await this.launch()
    const { browserContextId } = await browser.send<{ browserContextId: string }>(
      'Target.createBrowserContext',
      { disposeOnDetach: true },
    )
    try {
      await browser.send('Browser.setDownloadBehavior', { behavior: 'deny', browserContextId })
      await browser.send('Browser.setPermission', {
        permission: { name: 'notifications' },
        setting: 'denied',
        browserContextId,
      })
      return { browser, browserContextId }
    } catch (e) {
      void browser.send('Target.disposeBrowserContext', { browserContextId }).catch(() => {})
      throw e
    }
  }
  private check(s: Space, url: string, document: boolean, agent: boolean): Promise<boolean> {
    if (!workspacePageUrl(url) || this.hooks.ports().includes(Number(new URL(url).port)))
      return Promise.resolve(false)
    if (!document || !agent || !this.origins.needsAsking(s.id, url)) return Promise.resolve(true)
    const origin = new URL(url).origin
    const existing = s.approvals.get(origin)
    if (existing) return existing
    if (s.approvals.size) return Promise.resolve(false)
    const waits = [...s.waits.values()]
    for (const wait of waits) wait(true)
    const decision = this.origins
      .ask(s.id, origin)
      .then((answer) => answer === 'session' || answer === 'project')
      .finally(() => {
        for (const wait of waits) wait(false)
        s.approvals.delete(origin)
      })
    s.approvals.set(origin, decision)
    return decision
  }
  private async createPage(s: Space, agent: boolean, opener?: string) {
    if (this.pages.size + this.launchingPages >= 8)
      throw new Error('Close a browser tab before opening another one.')
    this.launchingPages++
    let page: Page | undefined
    let release: (() => void) | undefined
    try {
      s.context ??= this.context().catch((e) => {
        s.context = undefined
        throw e
      })
      const { browser, browserContextId } = await s.context
      const { targetId, sessionId } = await browser.newPage(browserContextId)
      release = () => void browser.send('Target.closeTarget', { targetId }).catch(() => {})
      const id = s.id
      const current = () => this.spaces.get(id) === s
      page = new Page(browser, targetId, sessionId, {
        changed: () => this.changed(id),
        frame: () => s.wake(),
        closed: () => this.closeTab(id, targetId),
        allowed: (url, doc) =>
          current()
            ? this.check(
                s,
                url,
                doc,
                s.strip.agent === targetId &&
                  this.tools.control(id).kind !== 'you' &&
                  this.tools.control(id).kind !== 'asks',
              )
            : Promise.resolve(false),
        popup: (url) => {
          if (!current() || s.strip.selected !== targetId) return
          const asAgent =
            s.strip.agent === targetId &&
            this.tools.control(id).kind !== 'you' &&
            this.tools.control(id).kind !== 'asks'
          void this.check(s, url, true, asAgent)
            .then(async (allowed) => {
              if (!allowed || !current() || !s.strip.has(targetId)) return
              const popup = await this.createPage(s, asAgent, targetId)
              await popup.open(url)
            })
            .catch(() => {})
        },
        dialog: (type, accept) => this.tools.dialogOpened(targetId, type, accept),
      })
      await page.enable()
      if (!current()) throw new Error('Browser closed')
      this.pages.get(s.strip.selected ?? '')?.stopWatching()
      s.strip.add(targetId, { select: true, agent, opener })
      this.pages.set(targetId, page)
      this.tools.watch(targetId, page)
      this.changed(id)
      return page
    } catch (e) {
      if (page) page.destroy()
      else release?.()
      throw e
    } finally {
      this.launchingPages--
    }
  }
  private state(s: Space): BrowserState {
    const selected = s.strip.selected
    const page = this.pages.get(selected ?? '')
    return {
      sessionId: s.id,
      selected,
      agentTab: s.strip.agent,
      tabs: s.strip.tabs.map((t) => {
        const p = this.pages.get(t.id)
        return {
          ...t,
          url: p?.url || null,
          title: p?.title || null,
          released: false,
          allowed: s.strip.isAllowed(t.id),
          loading: !!p?.loading,
        }
      }),
      url: page?.url || null,
      title: page?.title || null,
      page: !!(page?.url || page?.loading),
      loading: !!page?.loading,
      viewport: page?.viewport ?? null,
      agentUsed: !!selected && s.strip.agent === selected,
      canGoBack: !!page?.back,
      canGoForward: !!page?.forward,
      notice: page?.notice ?? null,
      control: this.tools.control(s.id),
      originRequest: this.origins.requestOf(s.id),
      annotating: false,
      devtoolsMode: 'closed',
      consoleErrorCount: 0,
    }
  }
  private changed(id: string) {
    const s = this.spaces.get(id)
    if (!s) return
    s.version = ++revision
    s.wake()
    this.hooks.tabs(id, sessionBrowserTabsOf(this.state(s)))
  }
  private close(s: Space) {
    s.version = ++revision
    this.spaces.delete(s.id)
    s.wake()
    for (const { id } of s.strip.tabs) {
      this.tools.forgetTab(id)
      this.pages.get(id)?.destroy()
      this.pages.delete(id)
    }
    s.strip.clear()
    this.origins.close(s.id)
    this.tools.forget(s.id)
    this.hooks.tabs(s.id, [])
    void s.context
      ?.then(({ browser, browserContextId }) =>
        browser.send('Target.disposeBrowserContext', { browserContextId }),
      )
      .catch(() => {})
  }
  closeTab(id: string, tab: string) {
    const s = this.spaces.get(id)
    if (!s?.strip.has(tab)) return
    if (s.strip.agent === tab) this.tools.agentTabClosed(id)
    s.strip.remove(tab)
    this.tools.forgetTab(tab)
    this.pages.get(tab)?.destroy()
    this.pages.delete(tab)
    if (!s.strip.size) this.close(s)
    else this.changed(id)
  }
  private select(s: Space, tab: string) {
    if (!s.strip.has(tab)) throw new Error('Browser tab closed')
    if (tab !== s.strip.selected) this.pages.get(s.strip.selected ?? '')?.stopWatching()
    s.strip.select(tab)
    this.changed(s.id)
  }
  async command(id: string, a: BrowserAction): Promise<BrowserUpdate> {
    const s = this.space(id)
    const p = this.pages.get(s.strip.selected ?? '')
    const reply = (): BrowserUpdate => ({ state: this.state(s), version: s.version })
    const locked = p && p.id === s.strip.agent && this.tools.controls.holdsInput(id)
    switch (a.kind) {
      case 'show':
        break
      case 'watch': {
        if (!p || p.id !== a.tab) break
        await p.watch()
        if (s.version === a.version && (!p.frame || p.frame.seq === a.after)) await s.wait()
        const result = reply()
        if (p.frame && p.frame.seq !== a.after && s.strip.selected === a.tab) result.frame = p.frame
        return result
      }
      case 'take':
        this.tools.takeOver(id)
        break
      case 'release':
        this.tools.releaseTakeover(id)
        break
      case 'hand':
        this.tools.handBack(id)
        break
      case 'answer':
        this.tools.answerAsk(id, a.outcome)
        break
      case 'origin':
        this.answerOrigin(id, a.id, a.decision)
        break
      case 'new':
        await this.createPage(s, false)
        break
      case 'close':
        this.close(s)
        break
      case 'select':
        this.select(s, a.tab)
        break
      case 'remove':
        this.closeTab(id, a.tab)
        break
      case 'revoke':
        this.allowTab(id, a.tab, false)
        break
      case 'capture':
        if (p)
          return {
            ...reply(),
            capture: (
              await p.sendCommand<{ data: string }>('Page.captureScreenshot', { format: 'png' })
            ).data,
          }
        break
      default: {
        if (locked) throw new Error('Take over the browser before interacting with this page.')
        if (a.kind === 'navigate') {
          const tab = p ?? (await this.createPage(s, false))
          if (!(await this.check(s, a.url, true, false)))
            throw new Error('This address is unavailable')
          await tab.open(a.url)
        } else if (p) {
          if ('tab' in a && a.tab !== p.id) throw new Error('The selected tab changed')
          switch (a.kind) {
            case 'size': {
              const size = a.mode === 'fit' ? null : PAGE_SIZES[a.mode]
              await p.resize(size?.width ?? p.width, size?.height ?? p.height, size)
              break
            }
            case 'resize':
              if (!p.viewport && (p.width !== a.width || p.height !== a.height))
                await p.resize(a.width, a.height, null)
              break
            case 'back':
            case 'forward':
              await p.travel(a.kind === 'back' ? -1 : 1)
              break
            case 'reload':
              await p.sendCommand('Page.reload')
              break
            case 'stop':
              await p.sendCommand('Page.stopLoading')
              break
            default:
              await p.input(a)
          }
        }
      }
    }
    return reply()
  }
  answerOrigin(id: string, requestId: number, decision: Parameters<BrowserOrigins['answer']>[2]) {
    this.origins.answer(id, requestId, decision)
  }
  call(r: BrowserCallRequest) {
    return this.tools.call(
      r.callId,
      r.sessionId,
      r.tool,
      r.args,
      r.projectPath,
      undefined,
      r.allowTab,
      r,
    )
  }
  hasWindow() {
    return !this.disposed
  }
  isReadOnly() {
    return false
  }
  setProject(id: string, project: string) {
    this.origins.setProject(id, project)
  }
  setOriginWait(id: string, call: number, fn: ((waiting: boolean) => void) | null) {
    if (fn) this.space(id).waits.set(call, fn)
    else this.spaces.get(id)?.waits.delete(call)
  }
  setDriving(id: string, driving: boolean) {
    const s = this.spaces.get(id)
    if (s) {
      s.driving = driving
      s.last = Date.now()
    }
  }
  agentTab(id: string) {
    const strip = this.spaces.get(id)?.strip
    if (!strip) return null
    const tab = strip.agent ?? strip.selected
    return tab && strip.usable(tab) ? strip.agentTarget() : null
  }
  tabContents(tab: string) {
    return this.pages.get(tab) ?? null
  }
  agentTabs(id: string) {
    const state = this.state(this.space(id))
    return {
      tabs: state.tabs.map((t) => ({ ...t, usable: t.allowed || t.by === 'agent' })),
      current: state.agentTab,
      selected: state.selected,
    }
  }
  allowTab(id: string, tab: string, allowed: boolean) {
    const s = this.spaces.get(id)
    if (!s?.strip.allow(tab, allowed)) return
    if (!allowed && s.strip.agent === tab) {
      s.strip.setAgent(null)
      this.tools.agentTabClosed(id)
    }
    this.changed(id)
  }
  userTabFor(id: string, tool: string, args: Record<string, unknown>) {
    const strip = this.spaces.get(id)?.strip
    if (!strip) return null
    let tab = strip.agent
    if (tool === 'browser_tabs') {
      if (args.action !== 'select' && args.action !== 'close') return null
      if (typeof args.index === 'number') tab = strip.at(args.index)?.id ?? null
    } else if (tool !== 'browser_navigate') tab ??= strip.selected
    return tab && !strip.usable(tab)
      ? { id: tab, title: this.pages.get(tab)?.title || this.pages.get(tab)?.url || tab }
      : null
  }
  async agentNewTab(id: string) {
    return (await this.createPage(this.space(id), true)).id
  }
  async agentSelectTab(id: string, tab: string) {
    const s = this.space(id)
    if (!s.strip.usable(tab)) throw new Error('Tab access denied')
    s.strip.setAgent(tab)
    this.select(s, tab)
  }
  async readyAgentTab(id: string) {
    const s = this.space(id)
    const tab = s.strip.agent
    if (tab && !s.strip.usable(tab)) throw new Error('Tab access denied')
  }
  async pointScale() {
    return 1
  }
  steady<T>(_tab: string, capture: () => Promise<T>) {
    return capture()
  }
  async resizeAgentTab(tab: string, size: PageSize) {
    const page = this.pages.get(tab)
    if (!page) throw new Error('Browser tab closed')
    await page.resize(size.width, size.height, size)
    return size
  }
  async load(id: string, url: string): Promise<NavigateResult> {
    const s = this.space(id)
    if (!(await this.check(s, url, true, true)) || this.spaces.get(id) !== s)
      return { ok: false, code: 'not_allowed', error: 'Site access denied.' }
    const tab = s.strip.agent
    const page = tab ? this.pages.get(tab) : await this.createPage(s, true)
    if (!page || !s.strip.usable(page.id))
      return { ok: false, code: 'not_allowed', error: 'Tab access denied.' }
    await page.open(url)
    return { ok: true, url: page.getURL(), title: page.title }
  }
  private async revisit(id: string, back: boolean): Promise<NavigateResult> {
    const p = this.pages.get(this.agentTab(id) ?? '')
    if (!p) return { ok: false, error: 'No browser page' }
    if (back) await p.travel(-1)
    else await p.sendCommand('Page.reload')
    return { ok: true, url: p.getURL(), title: p.title }
  }
  backAndWait(id: string) {
    return this.revisit(id, true)
  }
  reloadAndWait(id: string) {
    return this.revisit(id, false)
  }
}
