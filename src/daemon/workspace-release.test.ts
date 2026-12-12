import { generateKeyPairSync, sign } from 'node:crypto'
import { expect, it } from 'vitest'
import { workspaceRelease } from './workspace-release'

it('only accepts new workspace installers signed for this origin by the enrolled key', () => {
  const { publicKey, privateKey } = generateKeyPairSync('ed25519')
  const key = publicKey.export({ type: 'spki', format: 'der' }).toString('base64')
  const origin = 'https://workspace.example'
  const body = Buffer.from(`#!/bin/sh\norigin='${origin}'\nrevision='42'\n`)
  const signature = sign(null, body, privateKey)
  expect(workspaceRelease(body, signature, key, origin, 41)).toBe(true)
  expect(workspaceRelease(body, signature, key, origin, 42)).toBe(false)
  expect(workspaceRelease(body, signature, key, origin, 43)).toBe(false)
  const edited = Buffer.concat([body, Buffer.from('exit 0\n')])
  expect(() => workspaceRelease(edited, signature, key, origin, 41)).toThrow()
  expect(() => workspaceRelease(body, signature, key, 'https://other.example', 41)).toThrow()
  const foreign = sign(null, body, generateKeyPairSync('ed25519').privateKey)
  expect(() => workspaceRelease(body, foreign, key, origin, 41)).toThrow()
  expect(() => workspaceRelease(body, signature, key, origin, NaN)).toThrow()
})
