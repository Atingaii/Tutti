import { createHash } from 'node:crypto'

const maxBytes = 1024 * 1024
const prefix = 'data:image/jpeg;base64,'
const mimeTypes = new Set(['image/jpeg', 'image/png', 'image/webp'])

// The only URL accepted from an identity claim is a Google profile photo.
// Never follow the user-controlled URL of a GitHub profile or any redirects.
function googlePhoto(value) {
  if (typeof value !== 'string' || value.length > 2048) return
  const url = URL.parse(value)
  if (
    !url ||
    !/^https:\/\/lh[1-6]\.googleusercontent\.com$/.test(url.origin) ||
    url.username ||
    url.password ||
    !/^\/a-?\/[\w=-]+$/.test(url.pathname)
  )
    return
  return url.origin + url.pathname.replace(/=.*$/, '') + '=s192-c'
}

async function download(url, request) {
  const response = await request(url, {
    redirect: 'error',
    signal: AbortSignal.timeout(6000),
    headers: { Accept: [...mimeTypes].join(', ') },
  })
  const type = response.headers.get('content-type')?.split(';')[0].trim().toLowerCase()
  if (
    !response.ok ||
    !response.body ||
    !mimeTypes.has(type) ||
    Number(response.headers.get('content-length')) > maxBytes
  ) {
    await response.body?.cancel()
    throw Error('Avatar unavailable')
  }
  const chunks = []
  let size = 0
  for await (const chunk of response.body) {
    size += chunk.length
    if (size > maxBytes) throw Error('Avatar too large')
    chunks.push(chunk)
  }
  if (!size) throw Error('Avatar unavailable')
  return { type, bytes: Buffer.concat(chunks) }
}

export function avatars({ db, fail, saveProfile, publicProfile, request = fetch }) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS account_avatar_choices(
      account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
      source TEXT NOT NULL CHECK(source IN ('github','google','custom','none')), custom TEXT
    ) STRICT;
    CREATE TABLE IF NOT EXISTS account_identity_photos(
      provider TEXT NOT NULL,subject TEXT NOT NULL,picture TEXT NOT NULL,
      PRIMARY KEY(provider,subject),FOREIGN KEY(provider,subject)
        REFERENCES account_identities(provider,subject) ON DELETE CASCADE
    ) STRICT
  `)
  const setPhoto = db.prepare('INSERT OR REPLACE INTO account_identity_photos VALUES(?,?,?)')
  const getChoice = db.prepare(
    'SELECT source,custom FROM account_avatar_choices WHERE account_id=?',
  )
  const saveChoice = db.prepare('INSERT OR REPLACE INTO account_avatar_choices VALUES(?,?,?)')
  const links = db.prepare(`SELECT provider,subject,email,linked,picture FROM account_identities
    LEFT JOIN account_identity_photos USING(provider,subject) WHERE account_id=? ORDER BY linked,provider`)
  function remember(provider, identity) {
    const photo = provider === 'google' && googlePhoto(identity.picture)
    if (photo) setPhoto.run(provider, identity.subject, photo)
  }
  function pictures(id) {
    return links.all(id).map(({ provider, subject, email, linked, picture }) => {
      const url =
        provider === 'github' && /^[1-9]\d{0,18}$/.test(subject)
          ? 'https://avatars.githubusercontent.com/u/' + subject + '?s=192'
          : googlePhoto(picture)
      const pictureKey = url
        ? createHash('sha256')
            .update(JSON.stringify([id, linked, subject, url]))
            .digest('base64url')
        : undefined
      return { provider, email, pictureKey, url }
    })
  }
  function choice(id) {
    const profile = publicProfile.get(id)
    const row = getChoice.get(id)
    const source = row?.source ?? (profile?.avatarUrl ? 'custom' : undefined)
    const custom = source === 'custom' ? profile?.avatarUrl : row?.custom
    return { source, custom, profile }
  }
  function info(id) {
    const { source, custom } = choice(id)
    return {
      ...(source && { avatarOrigin: source }),
      hasCustomAvatar: !!custom,
      identities: pictures(id).map(({ provider, email, pictureKey }) => ({
        provider,
        email,
        pictureKey,
      })),
    }
  }
  function linkedPhoto(id, provider, key) {
    const photo = pictures(id).find((item) => item.provider === provider)
    if (!photo?.url || !key || photo.pictureKey !== key) fail(409, 'avatar_changed')
    return photo.url
  }
  async function preview(id, { provider, pictureKey }) {
    if (provider === 'custom') {
      const { custom } = choice(id)
      if (!custom) fail(409, 'avatar_changed')
      return { type: 'image/jpeg', bytes: Buffer.from(custom.slice(prefix.length), 'base64') }
    }
    const url = linkedPhoto(id, provider, pictureKey)
    return download(url, request).catch(() => fail(502, 'photo_unavailable'))
  }
  function update(id, body) {
    const { profile, source, custom } = choice(id)
    const { avatarOrigin, avatarUrl, automatic, pictureKey } = body
    if (body.nameOnly === true && !automatic) {
      saveProfile(id, body.name, profile?.avatarUrl ?? null)
      return
    }
    if (automatic && (source || !['github', 'google'].includes(avatarOrigin)))
      fail(409, 'avatar_changed')
    const name = automatic ? (profile?.name ?? null) : body.name
    if (avatarOrigin === undefined && avatarUrl === (profile?.avatarUrl ?? null)) {
      // Old clients also submit the current image when editing only the name.
      saveProfile(id, name, avatarUrl)
      return
    }
    const next = avatarOrigin ?? (avatarUrl === null ? 'none' : 'custom')
    if (
      !['github', 'google', 'custom', 'none'].includes(next) ||
      (next === 'none') !== (avatarUrl === null)
    )
      fail(400, 'invalid_profile')
    if (next === 'github' || next === 'google') linkedPhoto(id, next, pictureKey)
    saveProfile(id, name, avatarUrl)
    saveChoice.run(id, next, next === 'custom' || next === 'none' ? null : (custom ?? null))
  }
  function detach(id, provider) {
    const { source, custom, profile } = choice(id)
    if (source !== provider) return
    saveProfile(id, profile?.name ?? null, custom ?? null)
    if (custom) saveChoice.run(id, 'custom', null)
    else db.prepare('DELETE FROM account_avatar_choices WHERE account_id=?').run(id)
  }
  return { remember, info, preview, update, detach }
}
