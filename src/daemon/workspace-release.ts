import { createPublicKey, verify } from 'node:crypto'

/** Authenticate the exact bytes before reading the signed origin or release sequence. */
export function workspaceRelease(
  installer: Buffer,
  signature: Buffer,
  publicKey: string,
  origin: string,
  installed: number,
): boolean {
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
  if (
    /^origin='([^']+)'$/m.exec(text)?.[1] !== origin ||
    !Number.isSafeInteger(revision) ||
    !Number.isSafeInteger(installed) ||
    installed <= 0
  ) {
    throw new Error('Invalid workspace update origin or revision')
  }
  return revision > installed
}
