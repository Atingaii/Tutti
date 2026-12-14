import { createPublicKey, verify } from 'node:crypto'

/** Authenticate the exact bytes before reading the signed origin or release sequence. */
function signedRevision(
  installer: Buffer,
  signature: Buffer,
  publicKey: string,
  origin: string,
): number {
  const key = createPublicKey({
    key: Buffer.from(publicKey, 'base64'),
    format: 'der',
    type: 'spki',
  })
  if (key.asymmetricKeyType !== 'ed25519' || !verify(null, installer, key, signature)) {
    throw new Error('Workspace update signature is invalid')
  }
  const text = installer.toString('utf8')
  const revision = Number(/^revision='([1-9][0-9]*)'$/m.exec(text)?.[1])
  if (/^origin='([^']+)'$/m.exec(text)?.[1] !== origin || !Number.isSafeInteger(revision)) {
    throw new Error('Invalid workspace update origin or revision')
  }
  return revision
}

export function workspaceRelease(
  installer: Buffer,
  signature: Buffer,
  publicKey: string,
  origin: string,
  installed: number,
  confirmed?: number,
): boolean {
  const revision = signedRevision(installer, signature, publicKey, origin)
  if (
    confirmed !== undefined &&
    (confirmed !== revision ||
      confirmed <= installed ||
      !Number.isSafeInteger(confirmed) ||
      /^destination='[^']+'/m.test(installer.toString('utf8')))
  )
    throw new Error('The confirmed update has changed')
  if (!Number.isSafeInteger(installed) || installed <= 0)
    throw new Error('Invalid installed revision')
  if (revision !== installed) return revision > installed

  // A new enrollment at the old origin may already have these exact release bytes.
  const destination = /^destination='([^']+)'$/m.exec(installer.toString('utf8'))?.[1]
  const url = destination && URL.parse(destination)
  return !!url && url.protocol === 'https:' && url.origin === destination && destination !== origin
}

/** The original installer authorizes the move. Check the destination before sending credentials. */
export function verifyMigrationRelease(
  installer: Buffer,
  signature: Buffer,
  publicKey: string,
  from: string,
  to: string,
  revision: number,
): void {
  for (const origin of [from, to]) {
    const url = URL.parse(origin)
    if (!url || url.protocol !== 'https:' || url.origin !== origin) {
      throw new Error('Expected an HTTPS workspace origin')
    }
  }
  if (
    from === to ||
    !Number.isSafeInteger(revision) ||
    revision <= 0 ||
    signedRevision(installer, signature, publicKey, to) < revision
  ) {
    throw new Error('The destination must serve the same or a newer workspace release')
  }
}
