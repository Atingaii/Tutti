import { spawn } from 'node:child_process'
import { on } from 'node:events'
import process from 'node:process'
import { buffer } from 'node:stream/consumers'
import { BYTES_PER_FRAME } from '@shared/remote/channel'

export let starts = 0

export async function* goRead(handle, op, signal, offset = 0, length = -1) {
  signal?.throwIfAborted()
  const chunk = op === 'sha' ? 1024 * 1024 : BYTES_PER_FRAME
  starts++
  const child = spawn(process.env.ARCHIVE_READER, [op, chunk, offset, length].map(String), {
    stdio: [handle.fd, 'pipe', 'inherit', op === 'zip' ? 'pipe' : 'ignore'],
  })
  const closed = new Promise((resolve) => {
    child.on('error', (err) => resolve(err))
    child.on('close', (code) => resolve(code === 0 ? null : new Error('Reader failed')))
  })
  const stop = () => child.kill('SIGKILL')
  signal?.addEventListener('abort', stop, { once: true })
  const crc = op === 'zip' ? buffer(child.stdio[3]) : null
  crc?.catch(() => {})
  const readable = on(child.stdout, 'readable', { close: ['end', 'close'] })
  try {
    // Pipe reads can join the last few bytes of one frame to the next.
    while (!(await readable.next()).done) {
      let data
      while ((data = child.stdout.read(chunk)) !== null) {
        signal?.throwIfAborted()
        yield data
      }
    }
    signal?.throwIfAborted()
    const error = await closed
    if (error) throw error
    if (crc) {
      const hash = await crc
      if (hash.length !== 4) throw new Error('Invalid CRC')
      return hash.readUInt32BE()
    }
  } finally {
    signal?.removeEventListener('abort', stop)
    await readable.return()
    if (child.exitCode === null && child.signalCode === null) stop()
    await closed
  }
}

export async function goDigest(handle, signal) {
  const hash = await buffer(goRead(handle, 'sha', signal))
  if (hash.length !== 32) throw new Error('Invalid digest')
  return hash.toString('hex')
}
