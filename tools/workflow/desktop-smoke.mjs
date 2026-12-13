// Exercise the packaged renderer on a disposable native runner, without a real account or host.
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { glob, mkdir, writeFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import assert from 'node:assert/strict'

const mac = process.platform === 'darwin'
const pattern = mac ? 'dist/mac*/Tutti.app/Contents/MacOS/Tutti' : 'dist/win*-unpacked/Tutti.exe'
const store = process.platform === 'win32' && process.env.TUTTI_STORE_SMOKE === '1'
const [binary] = await Array.fromAsync(glob(store ? 'dist/store-check/Tutti.exe' : pattern))
assert(binary, 'Missing packaged desktop app')
const app = spawn(resolve(binary), ['--remote-debugging-port=9372', '--disable-gpu'], {
  stdio: 'inherit',
})
const deadline = Date.now() + 90000
async function waitFor(read, description) {
  while (Date.now() < deadline && app.exitCode === null) {
    const result = await read()
    if (result) return result
    await delay(500)
  }
  throw new Error('Failed to open ' + description + ', exit ' + app.exitCode)
}
try {
  const target = await waitFor(async () => {
    const pages = await fetch('http://127.0.0.1:9372/json/list')
      .then((res) => res.json())
      .catch(() => [])
    return pages.find(
      ({ type, url }) => type === 'page' && url.startsWith('file:') && url.includes('/index.html'),
    )
  }, 'local renderer')
  const socket = new WebSocket(target.webSocketDebuggerUrl)
  await once(socket, 'open')
  let id = 0
  async function send(method, params = {}) {
    const next = ++id
    socket.send(JSON.stringify({ id: next, method, params }))
    for (;;) {
      const [event] = await once(socket, 'message', { signal: AbortSignal.timeout(15000) })
      const response = JSON.parse(event.data)
      if (response.id !== next) continue
      assert(!response.error, response.error?.message)
      return response.result
    }
  }
  async function evaluate(expression) {
    const result = await send('Runtime.evaluate', {
      expression,
      returnByValue: true,
      awaitPromise: true,
    })
    assert(!result.exceptionDetails, result.exceptionDetails?.exception?.description)
    return result.result.value
  }
  await mkdir('screens', { recursive: true })
  async function capture(name) {
    const { data } = await send('Page.captureScreenshot')
    await writeFile('screens/' + name + '.png', Buffer.from(data, 'base64'))
  }
  await waitFor(() => evaluate("!!document.querySelector('.kob-cta button')"), 'welcome page')
  await delay(800)
  const login = await waitFor(
    () =>
      evaluate(`(() => {
      const button = document.querySelector('.kob-cta button:nth-of-type(2)')
      if (!button) return null
      const rect = button.getBoundingClientRect()
      const x = rect.x + rect.width / 2
      const y = rect.y + rect.height / 2
      return button.contains(document.elementFromPoint(x, y)) ? {x, y} : null
    })()`),
    'welcome page sign-in button',
  )
  await capture('welcome')
  assert.equal(await evaluate('window.tutti.client'), 'desktop')
  assert.equal(await evaluate('typeof window.require'), 'undefined')
  assert(
    await evaluate(`(async () => {
      const image = new Image()
      image.src = './winkfold/doodles-side-eye-5db74716.png'
      await image.decode()
      return image.naturalWidth > 0
    })()`),
    'Missing packaged Bot artwork',
  )
  if (!store && process.env.GITHUB_REPOSITORY === 'Atingaii/Tutti') {
    // Exercise the real window proxy and request filter without sending credentials or joining.
    const probe = `new Promise(resolve => {
      const id = Array.from(crypto.getRandomValues(new Uint8Array(26)),
        byte => 'abcdefghijklmnopqrstuvwxyz234567'[byte % 32]).join('')
      const relay = new WebSocket('wss://tutti.sparkon.cn/workspace/relay/v1/hosts/' + id + '/connect')
      const timer = setTimeout(() => finish(false), 7000)
      function finish(open) {
        clearTimeout(timer)
        relay.close()
        resolve(open)
      }
      relay.onopen = () => finish(true)
      relay.onerror = () => finish(false)
    })`
    assert((await evaluate(probe)) || (await evaluate(probe)), 'Workspace relay handshake failed')
    console.log('Packaged Bot artwork and workspace relay handshake verified')
  }
  if (store) {
    assert.deepEqual(await evaluate('window.tutti.updates.getStatus().then(s => s.state)'), {
      kind: 'off',
      reason: 'unsupported',
    })
  }
  assert.equal(
    await evaluate('window.tutti.app.getInfo().then(info => info.version)'),
    process.env.VERSION,
  )
  for (const type of ['mousePressed', 'mouseReleased']) {
    await send('Input.dispatchMouseEvent', { ...login, type, button: 'left', clickCount: 1 })
  }
  await waitFor(
    () => evaluate("!!document.querySelector('input[autocomplete=username]')"),
    'Tutti sign-in',
  )
  assert(await evaluate("!!document.querySelector('input[autocomplete=current-password]')"))
  for (const [theme, width, height] of [
    ['light', 1280, 800],
    ['dark', 800, 600],
  ]) {
    await send('Emulation.setDeviceMetricsOverride', {
      width,
      height,
      deviceScaleFactor: 1,
      mobile: false,
    })
    await evaluate(`document.documentElement.dataset.theme = '${theme}'`)
    await delay(500)
    await capture(theme)
  }
  if (!store) {
    await evaluate(
      'window.tutti.updates.check().then(status => { window.checkResult = status.state }); true',
    )
    const result = await waitFor(
      () => evaluate('window.checkResult'),
      'signed desktop update check',
    )
    console.log('Update check', result)
    assert(result.kind === 'available' || (result.kind === 'idle' && result.checkedAt))
  }
  socket.close()
} finally {
  if (app.exitCode === null) app.kill()
}
