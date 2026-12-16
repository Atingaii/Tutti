import { createHash, createPublicKey, randomBytes, verify } from 'node:crypto'
import { mailbox } from './registration.mjs'

const random = () => randomBytes(32).toString('base64url')
const token = (value) => typeof value === 'string' && /^[\w-]{43}$/.test(value)
const proof = (value) => createHash('sha256').update(value).digest('base64url')
const oauthCookie = '__Host-tutti-oauth'
const lifetime = 300000
const cookie = (value, ttl) =>
  oauthCookie + '=' + value + '; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=' + ttl
const github = 'https://github.com/login/oauth'
const google = 'https://accounts.google.com/o/oauth2/v2/auth'

export function oauthEnvironment(env) {
  return {
    github: { id: env.TUTTI_GITHUB_CLIENT_ID, secret: env.TUTTI_GITHUB_CLIENT_SECRET },
    google: {
      id: env.TUTTI_GOOGLE_CLIENT_ID,
      secret: env.TUTTI_GOOGLE_CLIENT_SECRET,
      desktopId: env.TUTTI_GOOGLE_DESKTOP_ID,
      desktopSecret: env.TUTTI_GOOGLE_DESKTOP_SECRET,
      androidId: env.TUTTI_GOOGLE_ANDROID_ID,
    },
  }
}

// Only short-lived proofs live here. Access tokens never become app credentials.
export function authorization({ oauth = {}, now, origin, fail }) {
  const flows = new Map()
  const providers = ['github', 'google'].filter((name) => oauth[name]?.id && oauth[name]?.secret)
  const enabled = (client) =>
    providers.includes('google') &&
    (client === 'desktop'
      ? !!(oauth.google.desktopId && oauth.google.desktopSecret)
      : !!oauth.google.androidId)
  let keys = []
  let checkKeysAt = 0
  let refreshing
  function begin({ response, body }, owner) {
    const { provider, client, action, challenge, port } = body
    if (
      !providers.includes(provider) ||
      !['login', 'link', 'register'].includes(action) ||
      !['web', 'app', 'desktop', 'android'].includes(client) ||
      !token(challenge) ||
      (action === 'link') !== !!owner ||
      (action === 'link' && client !== 'web') ||
      (action === 'register' && client !== 'web') ||
      (client === 'desktop' && (!Number.isInteger(port) || port < 1024 || port > 65535)) ||
      ((client === 'android' || (client === 'desktop' && provider === 'google')) &&
        (provider !== 'google' || !enabled(client)))
    )
      fail(400, 'invalid_request')
    const time = now()
    for (const [key, entry] of flows) if (entry.expires <= time) flows.delete(key)
    if (flows.size >= 2048) fail(429, 'rate_limited')
    const state = random(),
      nonce = random(),
      binding = random()
    const desktopGoogle = client === 'desktop' && provider === 'google'
    const redirect = desktopGoogle
      ? 'http://127.0.0.1:' + port + '/callback'
      : origin + '/api/workspace/oauth/' + provider + '/callback'
    const id = desktopGoogle ? oauth.google.desktopId : oauth[provider].id
    const secret = desktopGoogle ? oauth.google.desktopSecret : oauth[provider].secret
    const entry = {
      port,
      state,
      provider,
      action,
      client,
      challenge,
      nonce,
      binding,
      redirect,
      popup: action === 'link' && body.popup === true,
      id,
      secret,
      owner,
      expires: time + lifetime,
      invite: typeof body.invite === 'string' ? body.invite.slice(0, 80) : undefined,
    }
    flows.set(state, entry)
    if (client === 'android') return { state, nonce, clientId: id }
    if (client === 'web') response.setHeader('Set-Cookie', cookie(binding, 300))
    const url = new URL(provider === 'google' ? google : github + '/authorize')
    url.search = new URLSearchParams({
      client_id: id,
      redirect_uri: redirect,
      state,
      code_challenge: challenge,
      code_challenge_method: 'S256',
      ...(provider === 'google'
        ? { response_type: 'code', scope: 'openid email profile', nonce, prompt: 'select_account' }
        : { scope: 'user:email' }),
    })
    return { url: url.href, state }
  }

  function callback(request, response, provider, params) {
    const state = params.get('state'),
      flow = flows.get(state)
    if (
      !flow ||
      flow.expires <= now() ||
      flow.provider !== provider ||
      flow.ready ||
      (!['web', 'app'].includes(flow.client) &&
        !(flow.client === 'desktop' && provider === 'github')) ||
      params.getAll('state').length !== 1
    )
      fail(400, 'oauth_expired')
    const web = flow.client === 'web'
    if (
      web &&
      !(request.headers.cookie ?? '')
        .split(';')
        .some((v) => v.trim() === oauthCookie + '=' + flow.binding)
    )
      fail(403, 'oauth_expired')
    flows.delete(state)
    const code = params.get('code')
    const valid =
      !params.has('error') && params.getAll('code').length === 1 && code && code.length <= 2048
    let location = '/login#oauth-error=cancelled'
    if (valid) {
      const ticket = web ? random() : randomBytes(8).toString('hex').toUpperCase()
      flows.set(ticket, { ...flow, code, ready: true, expires: now() + 120000 })
      location = '/login#' + (web ? 'oauth' : 'tutti-code') + '=' + ticket
    }
    if (flow.popup)
      location =
        '/login#tutti-link=' + state + '=' + (valid ? location.split('=').at(-1) : 'cancelled')
    if (flow.client === 'desktop')
      location =
        'http://127.0.0.1:' +
        flow.port +
        '/callback?state=' +
        state +
        '&' +
        (valid ? 'ticket=' + location.split('=').at(-1) : 'error=cancelled')
    response.writeHead(303, {
      Location: location,
      'Cache-Control': 'no-store',
      'Referrer-Policy': 'no-referrer',
      ...(web ? { 'Set-Cookie': cookie('', 0) } : {}),
    })
    response.end()
  }
  async function read(url, options = {}) {
    const response = await (oauth.fetch ?? fetch)(url, {
      ...options,
      signal: AbortSignal.timeout(8000),
      redirect: 'error',
      headers: { Accept: 'application/json', 'User-Agent': 'Tutti Accounts', ...options.headers },
    })
    if (!response.ok) throw Error('Provider unavailable')
    return response.json()
  }
  async function googleIdentity(jwt, flow) {
    if (typeof jwt !== 'string' || jwt.length > 8192) throw Error()
    const chunks = jwt.split('.')
    const decode = (part) => JSON.parse(Buffer.from(part, 'base64url').toString('utf8'))
    const header = decode(chunks[0])
    if (chunks.length !== 3 || header.alg !== 'RS256' || typeof header.kid !== 'string')
      throw Error()
    if (checkKeysAt <= now()) {
      refreshing ??= read('https://www.googleapis.com/oauth2/v3/certs')
        .then((result) => {
          keys = result.keys.filter((k) => k.kty === 'RSA' && k.alg === 'RS256' && k.use === 'sig')
          checkKeysAt = now() + 600000
        })
        .finally(() => {
          refreshing = null
        })
      await refreshing
    }
    const key = keys.find((k) => k.kid === header.kid)
    if (
      !key ||
      !verify(
        'RSA-SHA256',
        Buffer.from(chunks[0] + '.' + chunks[1]),
        createPublicKey({ key, format: 'jwk' }),
        Buffer.from(chunks[2], 'base64url'),
      )
    )
      throw Error()
    const claims = decode(chunks[1])
    const time = now() / 1000
    if (
      !['accounts.google.com', 'https://accounts.google.com'].includes(claims.iss) ||
      claims.aud !== flow.id ||
      (claims.azp &&
        claims.azp !== flow.id &&
        !(flow.client === 'android' && claims.azp === oauth.google.androidId)) ||
      !Number.isFinite(claims.exp) ||
      claims.exp <= time ||
      !Number.isFinite(claims.iat) ||
      claims.iat > time + 60 ||
      claims.iat < time - 600 ||
      claims.nonce !== flow.nonce ||
      typeof claims.sub !== 'string' ||
      !claims.sub ||
      claims.sub.length > 255
    )
      throw Error()
    const email = claims.email_verified === true ? mailbox(claims.email) : null
    return {
      subject: claims.sub,
      email,
      authoritative: !!email && (email.endsWith('@gmail.com') || !!claims.hd),
      name: claims.name,
      picture: claims.picture,
    }
  }
  async function exchange(flow, verifier, body) {
    if (flow.client === 'android') return googleIdentity(body.idToken, flow)
    const googleFlow = flow.provider === 'google'
    const code = flow.client === 'desktop' && googleFlow ? body.code : flow.code
    if (typeof code !== 'string' || !code || code.length > 2048) throw Error()
    const result = await read(
      googleFlow ? 'https://oauth2.googleapis.com/token' : github + '/access_token',
      {
        method: 'POST',
        body: new URLSearchParams({
          client_id: flow.id,
          client_secret: flow.secret,
          redirect_uri: flow.redirect,
          grant_type: 'authorization_code',
          code,
          code_verifier: verifier,
        }),
      },
    )
    if (googleFlow) return googleIdentity(result.id_token, flow)
    if (!result.access_token) throw Error()
    const options = { headers: { Authorization: 'Bearer ' + result.access_token } }
    const user = await read('https://api.github.com/user', options)
    if (!Number.isSafeInteger(user.id) || user.id < 1) throw Error()
    const emails = await read('https://api.github.com/user/emails', options)
    const email = mailbox(emails.find((e) => e.verified === true && e.primary === true)?.email)
    return {
      subject: String(user.id),
      email,
      authoritative: !!email,
      name: user.name || user.login,
    }
  }
  async function finish(body) {
    const { ticket, verifier } = body
    const flow = flows.get(ticket)
    if (
      !flow ||
      (!flow.ready &&
        !(flow.client === 'desktop' && flow.provider === 'google') &&
        flow.client !== 'android') ||
      flow.expires <= now() ||
      !token(verifier) ||
      proof(verifier) !== flow.challenge
    )
      fail(400, 'oauth_expired')
    flows.delete(ticket)
    const identity = await exchange(flow, verifier, body).catch(() => fail(401, 'oauth_failed'))
    return {
      identity,
      action: flow.action,
      provider: flow.provider,
      owner: flow.owner,
      invite: flow.invite,
    }
  }
  return { begin, callback, finish, providers, enabled }
}
