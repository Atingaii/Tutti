import assert from 'node:assert/strict'
import { Buffer } from 'node:buffer'
import { execFile, execFileSync } from 'node:child_process'
import { createHash, generateKeyPairSync, sign } from 'node:crypto'
import { once } from 'node:events'
import {
  chmodSync,
  copyFileSync,
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  readdirSync,
  realpathSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { createServer } from 'node:https'
import { createServer as createSocketServer } from 'node:net'
import { tmpdir } from 'node:os'
import { basename } from 'node:path'
import { performance } from 'node:perf_hooks'
import process from 'node:process'
import { rootCertificates } from 'node:tls'
import { promisify } from 'node:util'

const exec = promisify(execFile)
const hash = (bytes) => createHash('sha256').update(bytes).digest('hex')
const text = (path) => readFileSync(path, 'utf8')
const mkdir = (path) => mkdirSync(path, { recursive: true, mode: 0o700 })
const remove = (path) => rmSync(path, { recursive: true, force: true })
const mode = (path) => statSync(path).mode & 0o777
const shell = (path, body) =>
  writeFileSync(path, '#!/bin/sh\nset -eu\n' + body + '\n', { mode: 0o700 })

const [, , helpers, build = 'out/daemon', option] = process.argv
assert(
  helpers && process.platform === 'linux' && process.getuid(),
  'Run as a regular Linux user with <helper-directory> [daemon-directory] [--bench]',
)
const arch = process.arch === 'x64' ? 'amd64' : process.arch
const binary = 'tutti-update-' + arch
const template = text('tools/workspace/install.sh')
const runtime = template.match(/^version=(.*)$/m)[1]
const { publicKey, privateKey } = generateKeyPairSync('ed25519')
const pin = publicKey.export({ type: 'spki', format: 'der' }).toString('base64')
const root = mkdtempSync(tmpdir() + '/t-')
const bin = root + '/bin'
const pkg = root + '/package'
const daemon = pkg + '/daemon'
const cert = root + '/cert.pem'
const key = root + '/key.pem'

function stage() {
  mkdir(bin)
  // No fallback to the real systemd tools or the user's PATH.
  const tools =
    'true uname id cat sh head tail readlink rm mv ln stat flock tar sha256sum openssl mktemp mkdir grep chmod install awk gzip dirname curl'
  for (const name of tools.split(' ')) symlinkSync('/usr/bin/' + name, bin + '/' + name)
  shell(bin + '/systemctl', 'if [ "$2" = restart ]; then echo restart >>"$HOME/restarts"; fi')
  shell(bin + '/loginctl', 'echo yes')
  shell(bin + '/sleep', 'exit 0')
  shell(bin + '/' + binary, 'echo unsafe >>"$HOME/untrusted"; exit 99')
  execFileSync(
    'openssl',
    [
      'req',
      '-x509',
      '-newkey',
      'ec',
      '-pkeyopt',
      'ec_paramgen_curve:P-256',
      '-nodes',
      '-subj',
      '/CN=127.0.0.1',
      '-addext',
      'subjectAltName=IP:127.0.0.1',
      '-days',
      '1',
      '-keyout',
      key,
      '-out',
      cert,
    ],
    { stdio: 'ignore' },
  )
  writeFileSync(root + '/ca.pem', text(cert) + '\n' + rootCertificates.join('\n'))
  mkdir(pkg + '/bin')
  copyFileSync('tools/daemon/kettu.sh', pkg + '/bin/kettu')
  chmodSync(pkg + '/bin/kettu', 0o700)
  cpSync(realpathSync(build), daemon, {
    recursive: true,
    filter: (path) =>
      !['node_modules', 'update-prices.mjs', 'tutti-update-amd64', 'tutti-update-arm64'].includes(
        basename(path),
      ),
  })
  writeFileSync(daemon + '/update-prices.mjs', 'console.log("Price fixture refreshed")\n')
  for (const cpu of ['amd64', 'arm64']) {
    const file = '/tutti-update-' + cpu
    copyFileSync(helpers + file, daemon + file)
  }
  const archive = root + '/release.tar.gz'
  execFileSync('tar', ['-czf', archive, '-C', pkg, '.'])
  return readFileSync(archive)
}

const environment = {
  PATH: bin,
  HOME: root,
  SSL_CERT_FILE: root + '/ca.pem',
  XDG_RUNTIME_DIR: root,
  DBUS_SESSION_BUS_ADDRESS: 'unix:path=' + root + '/no-bus',
  TUTTI_UPDATE_BINARY: bin + '/' + binary,
}

async function workspace(payload) {
  const digest = hash(payload)
  const requests = []
  let fault
  const site = createServer({ cert: readFileSync(cert), key: readFileSync(key) }, (req, res) => {
    const name = req.url
    requests.push([name, req.headers['user-agent']])
    if (name === '/workspace/install.sh') res.end(script)
    else if (name === '/workspace/install.sh.sig')
      res.end(fault === 'signature' ? Buffer.alloc(64) : signature)
    else if (name === archive) res.end(fault === 'archive' ? payload.subarray(1) : payload)
    else res.writeHead(404).end()
  })
  site.listen(0, '127.0.0.1')
  await once(site, 'listening')
  const origin = 'https://127.0.0.1:' + site.address().port
  const archive = '/workspace/daemon-' + digest + '.tar.gz'
  const script = Buffer.from(
    template
      .replace('@WORKSPACE_ORIGIN@', origin)
      .replace('@WORKSPACE_MIGRATE_TO@', '')
      .replace('@WORKSPACE_DAEMON_SHA256@', digest)
      .replace('@WORKSPACE_UPDATE_KEY@', pin)
      .replace('@WORKSPACE_REVISION@', '42'),
  )
  const signature = sign(null, script, privateKey)
  return {
    server: site,
    origin,
    archive,
    digest,
    requests,
    reset(scenario) {
      fault = scenario
      requests.length = 0
    },
  }
}

async function control(home, path, origin, scenario, version) {
  const turn = {
    sessionId: 'running',
    agentId: 'codex',
    turnStartedAt: Date.now() - 90000,
    canResumeAfterUpdate: true,
  }
  const restarts = () =>
    existsSync(home + '/restarts')
      ? text(home + '/restarts')
          .trim()
          .split('\n').length
      : 0
  let samples = 0
  const server = createSocketServer((connection) => {
    let frame = Buffer.alloc(0)
    connection.on('data', (chunk) => {
      frame = Buffer.concat([frame, chunk])
      if (frame.length < 4 || frame.length < 4 + frame.readUInt32BE()) return
      const { id, type, method } = JSON.parse(frame.subarray(4))
      assert.equal(type, 'request')
      assert(['status', 'busy.get'].includes(method))
      const state = scenario === 'rollback' && restarts() === 1 ? 'off' : 'connected'
      let result = {
        pid: 1000 + restarts(),
        service: true,
        stopping: false,
        version,
        hosts: {
          agent: { state: 'ready' },
          remote: { state: 'ready' },
          terminal: { state: 'idle' },
        },
        relay: { state: 'on', relays: [{ url: origin, connection: { state } }] },
      }
      if (method === 'busy.get') {
        samples++
        const sessions = ['resume', 'changed'].includes(scenario) ? [{ ...turn }] : []
        if (scenario === 'changed' && samples === 4) sessions[0].turnStartedAt++
        result = { incomplete: false, systemdCgroupKill: true, sessions, terminals: [] }
      }
      const reply = Buffer.from(JSON.stringify({ type: 'response', id, result }))
      const header = Buffer.alloc(4)
      header.writeUInt32BE(reply.length)
      connection.write(Buffer.concat([header, reply]))
    })
  })
  server.listen(path)
  await once(server, 'listening')
  return { server, turn, restarts, samples: () => samples }
}

async function check(site, version, scenario, native) {
  site.reset(scenario)
  const home = mkdtempSync(root + '/h')
  const base = home + '/.local/share/tutti'
  const data = base + '/data'
  const previous = base + '/releases/previous'
  const node = base + '/runtime/' + runtime + '/node'
  const current = base + '/current'
  for (const path of [data + '/remote', previous + '/daemon', node + '/bin']) mkdir(path)
  symlinkSync(process.execPath, node + '/bin/node')
  symlinkSync(node, previous + '/node')
  symlinkSync(pkg + '/bin', previous + '/bin')
  for (const file of ['chunks', 'main.cjs', 'update-prices.mjs'])
    symlinkSync(daemon + '/' + file, previous + '/daemon/' + file)
  const entry = '/daemon/workspace-update.cjs'
  copyFileSync(pkg + entry, previous + entry)
  if (native) copyFileSync(daemon + '/' + binary, previous + '/daemon/' + binary)
  else symlinkSync(bin + '/' + binary, previous + '/daemon/' + binary)
  symlinkSync(previous, current)
  writeFileSync(
    data + '/remote/workspace.json',
    JSON.stringify({
      origin: site.origin,
      familyId: 'family',
      accountId: 'owner',
      relayId: 'a'.repeat(26),
    }),
  )
  writeFileSync(data + '/remote/workspace-account.json', '{}')
  writeFileSync(base + '/install.lock', '')
  const installed = scenario === 'noop' ? 42 : 41
  writeFileSync(base + '/update-trust', pin + '\n' + installed + '\n', { mode: 0o600 })
  const service = await control(home, data + '/control.sock', site.origin, scenario, version)
  try {
    const started = performance.now()
    const result = await exec(process.execPath, [current + entry], {
      env: { ...environment, HOME: home },
      cwd: home,
      timeout: 16000,
    }).catch((error) => error)
    const elapsed = performance.now() - started
    const failed = ['signature', 'archive', 'rollback'].includes(scenario)
    const changed = !failed && !['noop', 'changed'].includes(scenario)
    assert.equal(result.code ?? 0, failed ? 1 : 0, result.stderr)
    assert.match(result.stdout, /Price fixture refreshed/)
    assert.equal(existsSync(home + '/untrusted'), false)
    assert.equal(site.requests.length, ['signature', 'noop'].includes(scenario) ? 2 : 3)
    for (const [, agent] of site.requests) assert.match(agent, native ? /^Go-http-client/ : /^curl/)
    assert.equal(readlinkSync(current), changed ? base + '/releases/' + site.digest : previous)
    assert.equal(service.restarts(), scenario === 'rollback' ? 2 : Number(changed))
    assert.equal(text(base + '/update-trust'), pin + '\n' + (changed ? 42 : installed) + '\n')
    assert.equal(mode(base + '/update-trust'), 0o600)
    assert(!readdirSync(base).some((name) => name.startsWith('.install.')))
    const resume = data + '/update-resume.json'
    assert.equal(existsSync(resume), scenario === 'resume')
    if (scenario === 'changed') assert.equal(service.samples(), 4)
    if (scenario === 'resume') {
      assert.equal(mode(resume), 0o600)
      const plan = JSON.parse(text(resume))
      assert.equal(plan.fromVersion, '41')
      assert.equal(plan.workspaceRevision, 42)
      assert.deepEqual(plan.sessions, [
        { sessionId: 'running', startedAt: service.turn.turnStartedAt, waitingForUser: false },
      ])
    }
    if (changed) {
      assert.match(result.stdout, /Computer online/)
      assert.equal(mode(home + '/.config/systemd/user/kettu-workspace-update.timer'), 0o600)
      assert.equal(hash(readFileSync(current + entry)), hash(readFileSync(pkg + entry)))
    }
    return elapsed
  } finally {
    service.server.close()
    remove(home)
  }
}

async function transfer(site, native) {
  site.reset()
  const path = root + '/archive'
  const url = site.origin + site.archive
  const start = performance.now()
  if (native)
    await exec(daemon + '/' + binary, ['archive', url, site.digest, path], { env: environment })
  else
    await exec(
      '/bin/sh',
      [
        '-c',
        'curl --fail --silent --show-error --location --proto-redir "=https" --retry 1 --connect-timeout 10 --max-time 180 "$1" -o "$2" && printf "%s  %s\\n" "$3" "$2" | sha256sum -c >/dev/null',
        'sh',
        url,
        path,
        site.digest,
      ],
      { env: environment },
    )
  const ms = performance.now() - start
  assert.equal(site.requests.length, 1)
  assert.equal(hash(readFileSync(path)), site.digest)
  remove(path)
  return ms
}

try {
  const payload = stage()
  const version = execFileSync(process.execPath, [daemon + '/main.cjs', '--version'], {
    env: environment,
    encoding: 'utf8',
  }).trim()
  const site = await workspace(payload)
  try {
    const benchmark = option === '--bench'
    const cases = benchmark
      ? ['transfer', 'noop', 'idle']
      : ['signature', 'archive', 'changed', 'resume', 'rollback']
    for (const scenario of cases)
      for (let i = 0; i < (benchmark ? 5 : 1); i++)
        for (const native of [false, true]) {
          const ms = await (scenario === 'transfer'
            ? transfer(site, native)
            : check(site, version, scenario, native))
          process.stdout.write(
            JSON.stringify({
              scenario,
              native,
              ms: +ms.toFixed(2),
              requests: site.requests.length,
              archiveBytes: payload.length,
            }) + '\n',
          )
        }
  } finally {
    site.server.close()
  }
} finally {
  remove(root)
}
