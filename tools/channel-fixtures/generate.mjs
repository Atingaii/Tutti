// Writes the channel and pairing code fixtures KettuKit's tests check against, by running the
// hosts' own Noise, channel and pairing code from a checkout of the public repository, and copies
// the hosts' relay and push vectors, on Node.js 24 or later, from this repository's root:
//
//   node --experimental-transform-types --import ./tools/channel-fixtures/register.mjs \
//     tools/channel-fixtures/generate.mjs <path to the Kettu checkout>

import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const repo = resolve(process.argv[2] ?? '')
const resources = resolve(import.meta.dirname, '../../Packages/KettuKit/Tests/KettuKitTests/Resources')
const out = join(resources, 'channel-fixtures.json')
const codesOut = join(resources, 'pairing-codes.json')
const relayOut = join(resources, 'relay-vectors.json')
const pushOut = join(resources, 'push-vectors.json')
const discoveryOut = join(resources, 'discovery-vectors.json')
const load = (file) => import(pathToFileURL(join(repo, 'src/shared/remote', file)).href)
const { Handshake, CipherState, importKeyPair } = await load('noise.ts')
const { Channel } = await load('channel.ts')
const { encodePairing, decodePairing, pairingLink, parsePairingLink, PAIRING_VERSION } =
  await load('pairing.ts')
const relayVectors = JSON.parse(readFileSync(join(repo, 'src/shared/remote/relay-vectors.json'), 'utf8'))
const pushVectors = JSON.parse(readFileSync(join(repo, 'src/shared/remote/push-vectors.json'), 'utf8'))

const hex = (bytes) => Buffer.from(bytes).toString('hex')
const fromHex = (text) => new Uint8Array(Buffer.from(text, 'hex'))
const sha256 = (bytes) => createHash('sha256').update(bytes).digest('hex')

/** The pattern the host's channel tests fill bytes with. */
function pattern(length) {
  const bytes = new Uint8Array(length)
  for (let index = 0; index < length; index++) bytes[index] = (index * 31 + 7) & 0xff
  return bytes
}

/** The value with every object's keys sorted, as the device writes them. */
function sorted(value) {
  if (Array.isArray(value)) return value.map(sorted)
  if (typeof value !== 'object' || value === null) return value
  return Object.fromEntries(
    Object.keys(value)
      .sort()
      .map((key) => [key, sorted(value[key])]),
  )
}

// Messages as the fixture writes them: JSON as it is, bytes as a stream id and hex or a pattern.
function toMessage(spec) {
  if ('json' in spec) return { kind: 'json', value: spec.json }
  const data = spec.pattern !== undefined ? pattern(spec.pattern) : fromHex(spec.data)
  return { kind: 'bytes', stream: spec.stream, data }
}

// Date.now() decides the hourly rekey; each message may say how far into the hour it is sent.
const realNow = Date.now
let clock = 0
Date.now = () => clock

/** Sends the messages on a channel whose sending key is `sendKey`, and keeps its frames. */
async function sealCase({ name, sendKey, rekeyBytes, messages, reproducible = true, large = false }) {
  messages = messages.map((spec) => ('json' in spec ? { ...spec, json: sorted(spec.json) } : spec))
  clock = 0
  const frames = []
  const channel = new Channel(
    { send: new CipherState(fromHex(sendKey)), receive: new CipherState(new Uint8Array(32)) },
    { write: (frame) => frames.push(frame), message: () => {}, end: () => {} },
    rekeyBytes === undefined ? {} : { rekeyBytes },
  )
  for (const spec of messages) {
    if (spec.at !== undefined) clock = spec.at
    await channel.send(toMessage(spec))
  }
  return {
    name,
    sendKey,
    ...(rekeyBytes === undefined ? {} : { rekeyBytes }),
    reproducible,
    messages,
    // Frames of a large message are kept as digests; a reproduced frame is checked against them.
    ...(large
      ? { frameDigests: frames.map(sha256), frameLengths: frames.map((frame) => frame.length) }
      : { frames: frames.map(hex) }),
  }
}

const KEY_A = '0f1e2d3c4b5a69788796a5b4c3d2e1f000112233445566778899aabbccddeeff'
const KEY_B = 'a0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebf'
const MINUTE = 60_000

const channels = [
  await sealCase({
    name: 'short JSON messages in one padded frame each',
    sendKey: KEY_A,
    messages: [
      { json: { method: 'sessions.list', params: {}, type: 'request', id: 1 } },
      { json: { id: 2, method: 'sessions.open', params: { sessionId: 's-1' }, type: 'request' } },
      { json: [1, -2, 3.5, true, false, null] },
      { json: 'a string' },
    ],
  }),
  await sealCase({
    name: 'JSON with text that needs escaping',
    sendKey: KEY_B,
    messages: [
      {
        json: {
          text: 'Quote " backslash \\ slash / tab \t newline \n return \r',
          unicode: '雪狐 🦊 café',
        },
      },
    ],
  }),
  await sealCase({
    name: 'JSON with control characters',
    sendKey: KEY_B,
    messages: [{ json: { text: 'bell \u0007 escape \u001b backspace \b form feed \f' } }],
  }),
  await sealCase({
    name: 'JSON with numbers the encoders write differently',
    sendKey: KEY_A,
    reproducible: false,
    messages: [{ json: [1e-7, 1e21, 0.1, 123456789.123] }],
  }),
  await sealCase({
    name: 'bytes messages with their stream ids',
    sendKey: KEY_A,
    messages: [
      { bytes: true, stream: 0xfffffffe, data: hex(pattern(5)) },
      { bytes: true, stream: 0, data: '' },
      { bytes: true, stream: 7, pattern: 249 },
      { bytes: true, stream: 7, pattern: 250 },
    ],
  }),
  await sealCase({
    name: 'JSON of 1,024 bytes, the most that is not compressed',
    sendKey: KEY_A,
    messages: [{ json: 'x'.repeat(1022) }],
  }),
  await sealCase({
    name: 'JSON over 1 KiB, raw-deflated',
    sendKey: KEY_B,
    reproducible: false,
    messages: [
      { json: 'x'.repeat(1023) },
      {
        json: {
          type: 'event',
          event: { type: 'session.update', text: 'The quick brown fox. '.repeat(400) },
        },
      },
    ],
  }),
  await sealCase({
    name: 'a bytes message at the frame limit and one a byte longer',
    sendKey: KEY_A,
    large: true,
    messages: [
      { bytes: true, stream: 2, pattern: 65516 - 4 },
      { bytes: true, stream: 2, pattern: 65516 - 3 },
    ],
  }),
  await sealCase({
    name: 'a bytes message across four frames',
    sendKey: KEY_B,
    large: true,
    messages: [{ bytes: true, stream: 3, pattern: 200_000 }],
  }),
  await sealCase({
    name: 'rekey after the byte limit',
    sendKey: KEY_A,
    rekeyBytes: 1000,
    messages: Array.from({ length: 10 }, (_, index) => ({ json: index })),
  }),
  await sealCase({
    name: 'rekey after an hour',
    sendKey: KEY_B,
    messages: [
      { json: 1, at: 0 },
      { json: 2, at: 59 * MINUTE },
      { json: 3, at: 60 * MINUTE },
      { json: 4, at: 60 * MINUTE },
    ],
  }),
]

Date.now = realNow

// A whole connection with fixed keys and the channel's own prologue: the IK handshake as the
// device starts it, then the device's hello and the host's welcome on the split ciphers.
const keys = {
  deviceStatic: '58a0be4d2e8ce4b2cf2f43c6bba7d1de4d7a0e1b8f0e8a6f6c4d1b7a0d9e8c71',
  deviceEphemeral: 'e0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e4f',
  hostStatic: '28f1e2d3c4b5a69788796a5b4c3d2e1f0f1e2d3c4b5a69788796a5b4c3d2e16b',
  hostEphemeral: '107f6e5d4c3b2a1908f7e6d5c4b3a291807f6e5d4c3b2a1908f7e6d5c4b3a25e',
}
const device = await importKeyPair(fromHex(keys.deviceStatic))
const host = await importKeyPair(fromHex(keys.hostStatic))
const initiator = await Handshake.create({
  role: 'initiator',
  pattern: 'IK',
  staticKey: device,
  remoteStaticKey: host.publicKey,
  ephemeral: await importKeyPair(fromHex(keys.deviceEphemeral)),
})
const responder = await Handshake.create({
  role: 'responder',
  pattern: 'IK',
  staticKey: host,
  accept: () => true,
  ephemeral: await importKeyPair(fromHex(keys.hostEphemeral)),
})
const first = await initiator.writeMessage()
await responder.readMessage(first)
const second = await responder.writeMessage()
await initiator.readMessage(second)

async function frames(ciphers, value) {
  const written = []
  const channel = new Channel(ciphers, {
    write: (frame) => written.push(frame),
    message: () => {},
    end: () => {},
  })
  await channel.send({ kind: 'json', value })
  return written.map(hex)
}

const hello = {
  client: { kind: 'ios', platform: 'ios', version: '0.1.0' },
  features: ['image-refs', 'tool-digests', 'tool-output-append', 'response-stream'],
  protocol: { max: 4, min: 1 },
  type: 'hello',
}
const welcome = {
  addresses: [{ host: '192.168.1.20', port: 47123 }],
  device: { id: '0f6e1ad3b8e2c47d95a6b1f0c3d2e4a5', name: 'iPhone' },
  features: [],
  host: { name: 'Studio', platform: 'darwin', version: '0.1.0' },
  protocol: 1,
  role: 'owner',
  terminal: false,
  type: 'welcome',
}
const connection = {
  ...keys,
  devicePublic: hex(device.publicKey),
  hostPublic: hex(host.publicKey),
  messages: [hex(first), hex(second)],
  handshakeHash: hex(initiator.handshakeHash),
  hello,
  helloFrames: await frames(await initiator.split(), hello),
  welcome,
  welcomeFrames: await frames(await responder.split(), welcome),
}

// The same connection while pairing: the IKpsk1 handshake with the code's secret, and a hello
// that adds the device's name and model.
const secret = '7c1d9e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d'
const pairingInitiator = await Handshake.create({
  role: 'initiator',
  pattern: 'IKpsk1',
  staticKey: device,
  remoteStaticKey: host.publicKey,
  psk: fromHex(secret),
  ephemeral: await importKeyPair(fromHex(keys.deviceEphemeral)),
})
const pairingResponder = await Handshake.create({
  role: 'responder',
  pattern: 'IKpsk1',
  staticKey: host,
  psk: fromHex(secret),
  accept: () => true,
  ephemeral: await importKeyPair(fromHex(keys.hostEphemeral)),
})
const pairingFirst = await pairingInitiator.writeMessage()
await pairingResponder.readMessage(pairingFirst)
const pairingSecond = await pairingResponder.writeMessage()
await pairingInitiator.readMessage(pairingSecond)
const pairingHello = sorted({ ...hello, device: { model: 'iPhone', name: 'iPhone' } })
const pairing = {
  secret,
  messages: [hex(pairingFirst), hex(pairingSecond)],
  handshakeHash: hex(pairingInitiator.handshakeHash),
  hello: pairingHello,
  helloFrames: await frames(await pairingInitiator.split(), pairingHello),
  welcome,
  welcomeFrames: await frames(await pairingResponder.split(), welcome),
}

// Pairing with a host of the same account: the IK handshake with the discovery prologue to the
// listed key, the device's commit to its nonce and the code both screens show.
const { DISCOVER_PROLOGUE, pairCommit, pairCode } = await load('discovery.ts')
const discoveryInitiator = await Handshake.create({
  role: 'initiator',
  pattern: 'IK',
  staticKey: device,
  remoteStaticKey: host.publicKey,
  prologue: DISCOVER_PROLOGUE,
  ephemeral: await importKeyPair(fromHex(keys.deviceEphemeral)),
})
const discoveryResponder = await Handshake.create({
  role: 'responder',
  pattern: 'IK',
  staticKey: host,
  prologue: DISCOVER_PROLOGUE,
  accept: () => true,
  ephemeral: await importKeyPair(fromHex(keys.hostEphemeral)),
})
const discoveryFirst = await discoveryInitiator.writeMessage()
await discoveryResponder.readMessage(discoveryFirst)
const discoverySecond = await discoveryResponder.writeMessage()
await discoveryInitiator.readMessage(discoverySecond)
const deviceNonce = pattern(32)
const hostNonce = fromHex('a1'.repeat(16) + '5e'.repeat(16))
const discoveryHash = discoveryInitiator.handshakeHash
const discovery = {
  ...keys,
  prologue: new TextDecoder().decode(DISCOVER_PROLOGUE),
  messages: [hex(discoveryFirst), hex(discoverySecond)],
  handshakeHash: hex(discoveryHash),
  deviceNonce: hex(deviceNonce),
  commit: await pairCommit(deviceNonce),
  hostNonce: hex(hostNonce),
  code: await pairCode(discoveryHash, hostNonce, deviceNonce),
  codes: await Promise.all(
    [0, 1, 2, 3, 4, 5, 6, 7].map(async (seed) => {
      const hash = new Uint8Array(32).fill(seed * 29 + 3)
      const ofHost = new Uint8Array(32).fill(seed * 7 + 1)
      const ofDevice = new Uint8Array(32).fill(255 - seed)
      return {
        handshakeHash: hex(hash),
        hostNonce: hex(ofHost),
        deviceNonce: hex(ofDevice),
        code: await pairCode(hash, ofHost, ofDevice),
      }
    }),
  ),
}

const commit = execFileSync('git', ['-C', repo, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
const source = `KettuAI/Kettu ${commit}, src/shared/remote`
const fixtures = { source, connection, pairing, channels }
writeFileSync(out, `${JSON.stringify(fixtures, null, 2)}\n`)
console.log(`Wrote ${out}`)
writeFileSync(discoveryOut, `${JSON.stringify({ source, ...discovery }, null, 2)}\n`)
console.log(`Wrote ${discoveryOut}`)

// Pairing codes as the hosts' encodePairing writes them, and texts their decodePairing refuses.
const HOST_KEY = '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a'
const RELAY_ID = relayVectors.key.id
// The pin of an owner's relay at an address: a SHA-256, base64url.
const PIN = Buffer.from(createHash('sha256').update('relay certificate').digest()).toString('base64url')
const SECRET = 'ffeeddccbbaa99887766554433221100f0e0d0c0b0a090807060504030201000'
const base64url = (bytes) =>
  Buffer.from(bytes).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
const bytesOf = (text) => new Uint8Array(Buffer.from(text, 'base64url'))

function codeCase(name, addresses, relay) {
  const payload = {
    version: PAIRING_VERSION,
    hostKey: fromHex(HOST_KEY),
    secret: fromHex(SECRET),
    addresses,
    ...(relay ? { relay } : {}),
  }
  const text = encodePairing(payload)
  const decoded = decodePairing(text)
  if (!decoded) throw new Error(`The host refuses its own code "${name}"`)
  return {
    name,
    text,
    link: pairingLink(payload),
    version: decoded.version,
    hostKey: hex(decoded.hostKey),
    secret: hex(decoded.secret),
    addresses: decoded.addresses,
    relay: decoded.relay ?? null,
  }
}

const many = (count) =>
  Array.from({ length: count }, (_, index) => ({ host: `10.0.0.${index + 1}`, port: 47000 + index }))
const codes = [
  codeCase('no addresses', []),
  codeCase('several addresses', [
    { host: '192.168.1.8', port: 47821 },
    { host: 'fd3c:9a1e:5b20::8', port: 47821 },
    { host: 'frp.example.com', port: 60021 },
  ]),
  codeCase('the 16 addresses a code carries at most', many(16)),
  codeCase('20 addresses, of which the code carries the first 16', many(20)),
  codeCase('IPv6 addresses and host names', [
    { host: '::1', port: 1 },
    { host: '2001:db8::42', port: 65535 },
    { host: 'Studio.local', port: 47821 },
    { host: 'dev_box-2.example.org', port: 8022 },
    { host: 'a'.repeat(253), port: 443 },
  ]),
  codeCase('a relay and no addresses', [], { id: RELAY_ID, urls: ['https://relay.kettu.sh'] }),
  codeCase('relays and an address', [{ host: '192.168.1.8', port: 47821 }], {
    id: RELAY_ID,
    urls: ['https://relay.kettu.sh', 'https://hk.relay.kettu.sh', 'http://localhost:8798'],
  }),
  codeCase('six relays, of which the code carries the first 4', [], {
    id: RELAY_ID,
    urls: ['a', 'b', 'c', 'd', 'e', 'f'].map((region) => `https://${region}.relay.kettu.sh`),
  }),
  codeCase('a relay list with none in it', [], { id: RELAY_ID, urls: [] }),
  codeCase('a pinned relay of the owner and no addresses', [], {
    id: RELAY_ID,
    urls: ['https://203.0.113.7:8443'],
    pin: PIN,
  }),
  codeCase('a pinned relay of the owner and an address', [{ host: '192.168.1.8', port: 47821 }], {
    id: RELAY_ID,
    urls: ['https://203.0.113.7'],
    pin: PIN,
  }),
  codeCase('a relay of the owner on a domain, without a pin', [], {
    id: RELAY_ID,
    urls: ['https://relay.example.com'],
  }),
]

const sample = bytesOf(codes[1].text)
const header = sample.subarray(0, 65)
const address = (host, port) => [host.length, ...Buffer.from(host, 'latin1'), port >> 8, port & 0xff]
const withAddresses = (...entries) => base64url(Uint8Array.of(...header, ...entries.flat()))
const relayHeader = Uint8Array.of(2, ...header.subarray(1), ...bytesOf(codes[8].text).subarray(65, 81))
const pinnedHeader = Uint8Array.of(3, ...relayHeader.subarray(1))
const withPin = (count, entries, pin) =>
  base64url(Uint8Array.of(...pinnedHeader, count, ...entries.flat(), ...pin))
const pinBytes = [...bytesOf(PIN)]
const relayEntry = (url) => [url.length, ...Buffer.from(url, 'latin1')]
const withRelays = (count, ...entries) => base64url(Uint8Array.of(...relayHeader, count, ...entries.flat()))
const refused = [
  { name: 'the next version', text: base64url(Uint8Array.of(4, ...sample.subarray(1))) },
  { name: 'version 0', text: base64url(Uint8Array.of(0, ...sample.subarray(1))) },
  { name: 'cut inside the secret', text: base64url(sample.subarray(0, 64)) },
  { name: 'empty', text: '' },
  { name: 'an address cut short', text: base64url(sample.subarray(0, sample.length - 1)) },
  { name: 'an address without its port', text: withAddresses([3, ...Buffer.from('a.b')]) },
  { name: 'an address of no length', text: withAddresses([0, 0x12, 0x34]) },
  { name: 'a host with a slash', text: withAddresses(address('a/b', 80)) },
  { name: 'a host with a space', text: withAddresses(address('my mac', 80)) },
  { name: 'a host beyond ASCII', text: withAddresses(address('café', 80)) },
  { name: 'port 0', text: withAddresses(address('10.0.0.1', 0)) },
  {
    name: '17 addresses',
    text: withAddresses(...many(17).map(({ host, port }) => address(host, port))),
  },
  { name: 'standard base64 characters', text: codes[1].text.replace(/[-_]/g, '+') + '+/' },
  { name: 'base64 padding', text: `${codes[0].text}=` },
  { name: 'a length base64 cannot have', text: `${codes[0].text}AA` },
  { name: 'not base64 at all', text: 'not base64!' },
  { name: 'a link to another site', text: `https://example.com/pair#${codes[1].text}` },
  { name: 'the pairing page without a code', text: 'https://kettu.sh/pair' },
  { name: 'a link with an empty code', text: 'https://kettu.sh/pair#' },
  { name: 'a relay part cut inside its id', text: base64url(relayHeader.subarray(0, 70)) },
  { name: 'a relay part without its count', text: base64url(relayHeader) },
  { name: 'five relays', text: withRelays(5, ...['a', 'b', 'c', 'd', 'e'].map((r) => relayEntry(`https://${r}.relay.kettu.sh`))) },
  { name: 'a relay cut short', text: withRelays(1, relayEntry('https://relay.kettu.sh').slice(0, 10)) },
  { name: 'fewer relays than the count', text: withRelays(2, relayEntry('https://relay.kettu.sh')) },
  { name: 'a relay of no length', text: withRelays(1, [0]) },
  { name: 'a relay with a path', text: withRelays(1, relayEntry('https://relay.kettu.sh/v1')) },
  { name: 'a relay that is no origin', text: withRelays(1, relayEntry('relay.kettu.sh')) },
  { name: 'a relay over another scheme', text: withRelays(1, relayEntry('wss://relay.kettu.sh')) },
  { name: 'a relay in capitals', text: withRelays(1, relayEntry('https://Relay.kettu.sh')) },
  { name: 'a relay with its default port', text: withRelays(1, relayEntry('https://relay.kettu.sh:443')) },
  { name: 'a pin cut short', text: withPin(1, [relayEntry('https://203.0.113.7')], pinBytes.slice(0, 31)) },
  { name: 'a pin on an http relay', text: withPin(1, [relayEntry('http://203.0.113.7')], pinBytes) },
  { name: 'a pin without a relay', text: withPin(0, [], pinBytes) },
]
for (const { name, text } of refused) {
  const decoded = text.includes('#') || text.startsWith('https:') ? parsePairingLink(text) : decodePairing(text)
  if (decoded) throw new Error(`The host takes "${name}", which the fixture says it refuses`)
}
// A wrong host, port 0 and 17 addresses never come from encodePairing; check it agrees.
for (const bad of [{ host: 'a/b', port: 80 }, { host: '10.0.0.1', port: 0 }]) {
  let threw = false
  try {
    encodePairing({ version: 1, hostKey: fromHex(HOST_KEY), secret: fromHex(SECRET), addresses: [bad] })
  } catch {
    threw = true
  }
  if (!threw) throw new Error(`encodePairing takes ${JSON.stringify(bad)}`)
}

writeFileSync(codesOut, `${JSON.stringify({ source, codes, refused }, null, 2)}\n`)
console.log(`Wrote ${codesOut}`)

// The relay's vectors as the hosts test with them, with where they come from.
writeFileSync(relayOut, `${JSON.stringify({ source, ...relayVectors }, null, 2)}\n`)
console.log(`Wrote ${relayOut}`)

// The push vectors: envelopes the hosts seal to a device, which the app opens.
writeFileSync(pushOut, `${JSON.stringify({ source, ...pushVectors }, null, 2)}\n`)
console.log(`Wrote ${pushOut}`)
