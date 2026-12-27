import { expect, it } from 'vitest'
import { DISK_FILE_BYTES } from '../artifact-files'
import { MAX_MESSAGE } from './channel'
import { downloadFields } from './download-response'

it('validates the ordinary download budget and retains large artifact exports', () => {
  const ordinary = { result: { bytes: { $stream: 2, size: MAX_MESSAGE } } }
  expect(downloadFields(ordinary, 'artifacts.file', () => false, false).valid).toBe(true)
  const exported = {
    result: {
      files: [
        { path: 'document.md', bytes: { $stream: 2, size: DISK_FILE_BYTES } },
        { path: 'first.png', bytes: { $stream: 4, size: DISK_FILE_BYTES } },
      ],
    },
  }
  expect(downloadFields(exported, 'artifacts.file', () => false, false).valid).toBe(false)
  expect(downloadFields(exported, 'artifacts.export', () => false, false).valid).toBe(true)
})

it('requires each field download to name a separate stream', () => {
  const first = { $stream: 2, size: 1 }
  const second = { $stream: 4, size: 1 }
  const response = { result: { first, second } }
  const prepare = () => downloadFields(response, 'artifacts.file', () => false, true)
  expect(prepare().valid).toBe(true)
  second.$stream = first.$stream
  expect(prepare().valid).toBe(false)
})
