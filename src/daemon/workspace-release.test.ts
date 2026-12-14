import { generateKeyPairSync, sign } from 'node:crypto'
import { expect, it } from 'vitest'
import { verifyMigrationRelease, workspaceRelease } from './workspace-release'

it('only accepts new workspace installers signed for this origin by the enrolled key', () => {
  const { publicKey, privateKey } = generateKeyPairSync('ed25519')
  const key = publicKey.export({ type: 'spki', format: 'der' }).toString('base64')
  const origin = 'https://workspace.example'
  const body = Buffer.from(`#!/bin/sh\norigin='${origin}'\nrevision='42'\n`)
  const signature = sign(null, body, privateKey)
  expect(workspaceRelease(body, signature, key, origin, 41)).toBe(true)
  expect(() => workspaceRelease(body, signature, key, origin, 41, 43)).toThrow()
  expect(workspaceRelease(body, signature, key, origin, 41, 42)).toBe(true)
  expect(workspaceRelease(body, signature, key, origin, 42)).toBe(false)
  expect(workspaceRelease(body, signature, key, origin, 43)).toBe(false)
  const edited = Buffer.concat([body, Buffer.from('exit 0\n')])
  expect(() => workspaceRelease(edited, signature, key, origin, 41)).toThrow()
  expect(() => workspaceRelease(body, signature, key, 'https://other.example', 41)).toThrow()
  const foreign = sign(null, body, generateKeyPairSync('ed25519').privateKey)
  expect(() => workspaceRelease(body, foreign, key, origin, 41)).toThrow()
  expect(() => workspaceRelease(body, signature, key, origin, NaN)).toThrow()
})

it('only moves an enrollment to a distinct HTTPS origin with the same signing key and a current release', () => {
  const pair = generateKeyPairSync('ed25519')
  const key = pair.publicKey.export({ type: 'spki', format: 'der' }).toString('base64')
  const from = 'https://before.example'
  const to = 'https://after.example'
  const check = (target: string, revision = 42, signer = pair.privateKey, site = target) => {
    const content = Buffer.from(`origin='${site}'\nrevision='${revision}'\n`)
    verifyMigrationRelease(content, sign(null, content, signer), key, from, target, 42)
  }
  expect(() => check(to)).not.toThrow()
  expect(() => check(to, 43)).not.toThrow()
  expect(() => check(to, 41)).toThrow()
  expect(() => check(to, 42, generateKeyPairSync('ed25519').privateKey)).toThrow()
  expect(() => check(to, 42, pair.privateKey, from)).toThrow()
  for (const target of [from, 'http://after.example', to + '/path', 'https://user@after.example']) {
    expect(() => check(target)).toThrow()
  }
})

it('retries a signed move at the installed revision without accepting a downgrade', () => {
  const { publicKey, privateKey } = generateKeyPairSync('ed25519')
  const key = publicKey.export({ type: 'spki', format: 'der' }).toString('base64')
  const origin = 'https://before.example'
  const accepts = (destination: string, installed: number) => {
    const script = Buffer.from(`origin='${origin}'\ndestination='${destination}'\nrevision='42'\n`)
    return workspaceRelease(script, sign(null, script, privateKey), key, origin, installed)
  }
  expect(accepts('https://after.example', 42)).toBe(true)
  expect(accepts('https://after.example', 43)).toBe(false)
  expect(accepts(origin, 42)).toBe(false)
  expect(accepts('', 42)).toBe(false)
  expect(accepts('http://after.example', 42)).toBe(false)
})
