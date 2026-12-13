// No listeners on websites. Only the desktop's native port carries commands.
let port
let state
let connecting
let problem
const attached = new Set()
const created = new Set()
const pending = new Map()
const sliceSize = 700 * 1024
const maxBytes = 64 * 1024 * 1024
const text = new TextEncoder()
const retry = 'tutti-reconnect'
let attempts = 0
let fastRetry
function retryConnection() {
  clearTimeout(fastRetry)
  // The alarm survives MV3 worker suspension. Short retries cover desktop upgrades.
  void chrome.alarms.create(retry, { delayInMinutes: 0.5 })
  if (problem !== 'version' && problem !== 'host' && attempts < 3) {
    fastRetry = setTimeout(connect, [1500, 4000, 10000][attempts++])
  }
}

function send(message) {
  if (!port) return
  const bytes = text.encode(JSON.stringify(message))
  if (bytes.length <= 768 * 1024) return port.postMessage(message)
  if (bytes.length > maxBytes) throw new Error('Browser message too large')
  let raw = ''
  for (let i = 0; i < bytes.length; i += 16384) {
    raw += String.fromCharCode(...bytes.subarray(i, i + 16384))
  }
  const data = btoa(raw)
  const id = crypto.randomUUID()
  const total = Math.ceil(data.length / sliceSize)
  for (let seq = 0; seq < total; seq++) {
    port.postMessage({
      type: 'chunk',
      id,
      seq,
      total,
      data: data.slice(seq * sliceSize, (seq + 1) * sliceSize),
    })
  }
}

function unpack(frame) {
  if (frame.type !== 'chunk') return frame
  const { id, seq, total, data } = frame
  if (
    typeof id !== 'string' ||
    !Number.isInteger(total) ||
    total < 1 ||
    total > 125 ||
    typeof data !== 'string' ||
    data.length > sliceSize
  )
    return
  if (seq === 0 && pending.size < 3) {
    pending.set(id, { total, parts: [], timer: setTimeout(() => pending.delete(id), 30000) })
  }
  const item = pending.get(id)
  if (!item || item.total !== total || seq !== item.parts.length) return
  item.parts.push(data)
  if (item.parts.length !== total) return
  clearTimeout(item.timer)
  pending.delete(id)
  const raw = atob(item.parts.join(''))
  if (raw.length > maxBytes) return
  const bytes = new Uint8Array(raw.length)
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i)
  return JSON.parse(new TextDecoder().decode(bytes))
}

function supported(tab) {
  const url = tab.pendingUrl || tab.url
  return (
    !tab.incognito && (/^https?:\/\//.test(url) || (created.has(tab.id) && url === 'about:blank'))
  )
}
function record(tab) {
  return {
    tabId: tab.id,
    windowId: tab.windowId,
    title: tab.title || '',
    url: tab.pendingUrl || tab.url,
    active: tab.active,
    groupId: tab.groupId,
    inKettuGroup: created.has(tab.id),
  }
}
function allowed(id) {
  return created.has(id) || state?.permittedTabIds?.includes(id)
}
async function detach(id) {
  if (attached.delete(id)) await chrome.debugger.detach({ tabId: id }).catch(() => {})
}
async function execute(method, params, source) {
  const { tabId, url } = params
  if (method === 'tabs.list')
    return { tabs: (await chrome.tabs.query({})).filter(supported).map(record) }
  if (method === 'tabs.create') {
    if (url !== 'about:blank' && !/^https?:\/\//.test(url)) throw new Error('Unsupported URL')
    const tab = await chrome.tabs.create({ url, active: params.active !== false })
    if (tab.incognito || source !== port) throw new Error('Tab unavailable')
    created.add(tab.id)
    try {
      const [group] = await chrome.tabGroups.query({ windowId: tab.windowId, title: 'Tutti' })
      const groupId = await chrome.tabs.group({ tabIds: [tab.id], groupId: group?.id })
      if (!group) await chrome.tabGroups.update(groupId, { title: 'Tutti', color: 'orange' })
    } catch {
      /* Tab grouping is optional in other Chromium browsers. */
    }
    return { tab: record(await chrome.tabs.get(tab.id)) }
  }
  if (!Number.isInteger(tabId)) throw new Error('Missing tab')
  if (method === 'cdp.detach') return detach(tabId)
  const tab = await chrome.tabs.get(tabId)
  if (source !== port || !supported(tab) || !allowed(tabId)) throw new Error('Tab is not shared')
  switch (method) {
    case 'tabs.focus':
      await chrome.windows.update(tab.windowId, { focused: true })
      await chrome.tabs.update(tabId, { active: true })
      return
    case 'tabs.close':
      if (!created.has(tabId)) throw new Error('Only Tutti tabs may be closed')
      return chrome.tabs.remove(tabId)
    case 'cdp.attach':
      if (!attached.has(tabId)) {
        await chrome.debugger.attach({ tabId }, '1.3')
        attached.add(tabId)
        if (source !== port || !allowed(tabId)) return detach(tabId)
      }
      return
    case 'cdp.send':
      if (!attached.has(tabId)) throw new Error('Debugger disconnected')
      return chrome.debugger.sendCommand({ tabId }, params.method, params.params || {})
    case 'overlay.setInjecting':
      return chrome.action.setBadgeText({ tabId, text: params.active ? 'AI' : '' })
    default:
      throw new Error('Unknown browser operation')
  }
}

function refreshPopup() {
  chrome.runtime.sendMessage({ type: 'refresh' }).catch(() => {})
}
async function receive(source, frame) {
  if (source !== port) return
  const msg = unpack(frame)
  if (!msg) return
  if (msg.type === 'ping') return send({ type: 'pong', ts: msg.ts })
  if (msg.type === 'welcome' || msg.type === 'stateSync') {
    if (!Array.isArray(msg.state?.sharedTabIds) || !Array.isArray(msg.state?.ownedTabIds)) {
      problem = 'version'
      throw new Error('Unsupported browser protocol')
    }
    problem = undefined
    state = msg.state
    if (msg.type === 'welcome') {
      attempts = 0
      clearTimeout(fastRetry)
      void chrome.alarms.clear(retry)
    }
    for (const id of attached) if (!allowed(id)) void detach(id)
    if (state.controlKind !== 'agent')
      for (const tabId of attached) void chrome.action.setBadgeText({ tabId, text: '' })
    refreshPopup()
    return
  }
  if (msg.type !== 'req' || !state) return
  try {
    const result = await execute(msg.method, msg.params || {}, source)
    if (source === port) send({ type: 'reply', id: msg.id, ok: true, result })
  } catch (e) {
    if (source === port) send({ type: 'reply', id: msg.id, ok: false, error: e.message })
  }
}
async function start() {
  const { instanceId = crypto.randomUUID(), profileName = 'Default' } =
    await chrome.storage.local.get(['instanceId', 'profileName'])
  await chrome.storage.local.set({ instanceId })
  const conn = chrome.runtime.connectNative('cn.sparkon.tutti.browser')
  port = conn
  problem = 'connecting'
  const handshake = setTimeout(() => {
    if (port === conn && !state) {
      problem = 'desktop'
      conn.disconnect()
      disconnect()
    }
  }, 8000)
  const disconnect = () => {
    clearTimeout(handshake)
    if (port !== conn) return
    port = state = undefined
    for (const item of pending.values()) clearTimeout(item.timer)
    pending.clear()
    created.clear()
    for (const id of attached) void detach(id)
    refreshPopup()
    retryConnection()
  }
  conn.onMessage.addListener((frame) => {
    void receive(conn, frame).catch(() => {
      conn.disconnect()
      disconnect()
    })
  })
  conn.onDisconnect.addListener(() => {
    const reason = chrome.runtime.lastError?.message ?? ''
    if (port === conn && problem !== 'version') {
      problem = /not found|forbidden|not registered/i.test(reason) ? 'host' : 'desktop'
    }
    disconnect()
  })
  const edge = navigator.userAgent.includes('Edg/')
  send({
    type: 'hello',
    instanceId,
    profileName,
    browserName: edge ? 'Microsoft Edge' : 'Google Chrome',
    browserId: edge ? 'edge' : 'chrome',
    browserVersion: navigator.userAgent.match(/(?:Edg|Chrome)\/([\d.]+)/)?.[1],
    extensionId: chrome.runtime.id,
    extensionVersion: chrome.runtime.getManifest().version,
  })
}
function connect() {
  if (!port)
    connecting ??= start()
      .catch(() => {
        problem = 'host'
        if (port) {
          port.disconnect()
          port = state = undefined
        }
        refreshPopup()
        retryConnection()
      })
      .finally(() => {
        connecting = undefined
      })
  return connecting
}
chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === retry) void connect()
})
chrome.runtime.onStartup.addListener(connect)
chrome.runtime.onSuspendCanceled?.addListener(connect)
chrome.runtime.onInstalled.addListener(connect)
chrome.debugger.onEvent.addListener(({ tabId }, method, params) => {
  if (attached.has(tabId) && allowed(tabId)) send({ type: 'cdpEvent', tabId, method, params })
})
chrome.debugger.onDetach.addListener(({ tabId }, reason) => {
  attached.delete(tabId)
  send({ type: 'debuggerDetached', tabId, reason })
  void chrome.action.setBadgeText({ tabId, text: '' }).catch(() => {})
  refreshPopup()
})
chrome.tabs.onUpdated.addListener((tabId, change, tab) => {
  if (!state || tab.incognito) return
  if (supported(tab)) {
    if (change.title || change.url || change.status === 'complete' || change.groupId !== undefined)
      send({ type: 'tabUpdated', tab: record(tab) })
  } else if (change.url) {
    void detach(tabId)
    created.delete(tabId)
    send({ type: 'tabRemoved', tabId })
  }
})
chrome.tabs.onRemoved.addListener((tabId) => {
  created.delete(tabId)
  attached.delete(tabId)
  send({ type: 'tabRemoved', tabId })
})
async function popup(msg) {
  if (msg.action === 'connect') await connect()
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true })
  const tabId = tab?.id
  const valid = !!tab && supported(tab)
  if (state && msg.action && msg.action !== 'connect') {
    const action = msg.action
    if (action === 'renameProfile') {
      const profileName = msg.profileName?.trim().slice(0, 48)
      if (profileName) {
        await chrome.storage.local.set({ profileName })
        send({ type: 'userAction', action, profileName })
      }
    } else if (action === 'focusKettu' || (valid && msg.tabId === tabId)) {
      if (action === 'revokeTab') {
        created.delete(tabId)
        state.permittedTabIds = state.permittedTabIds?.filter((id) => id !== tabId)
        await detach(tabId)
      }
      send({ type: 'userAction', action, tabId })
    }
  }
  return {
    state,
    problem,
    tabId,
    valid,
    attached: attached.has(tabId),
    owned: created.has(tabId),
    profileName: (await chrome.storage.local.get('profileName')).profileName,
  }
}
chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  if (sender.url !== chrome.runtime.getURL('popup.html')) return
  popup(msg).then(reply, () => reply({}))
  return true
})
void connect()
