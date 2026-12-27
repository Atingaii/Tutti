import { describe, expect, it } from 'vitest'
import { dataChannelTransport, type DataChannelLike } from './datachannel-transport'

function channel() {
  let closes = 0
  const rtc: DataChannelLike = {
    readyState: 'open',
    binaryType: 'arraybuffer',
    bufferedAmount: 0,
    bufferedAmountLowThreshold: 0,
    onopen: null,
    onclose: null,
    onmessage: null,
    onerror: null,
    onbufferedamountlow: null,
    send: () => {},
    close: () => {
      closes++
      rtc.onclose?.({})
    },
  }
  return {
    link: dataChannelTransport(rtc),
    deliver: (data: Uint8Array) => rtc.onmessage?.({ data }),
    closes: () => closes,
  }
}

describe('paused transport reads', () => {
  it('honors a pause in the middle of draining messages received before the listener', () => {
    const { link, deliver } = channel()
    const received: number[] = []
    deliver(Uint8Array.of(1))
    deliver(Uint8Array.of(2))
    link.onMessage((message) => {
      received.push(message[0]!)
      if (message[0] === 1) link.pause()
    })
    deliver(Uint8Array.of(3))
    expect(received).toEqual([1])
    link.resume()
    expect(received).toEqual([1, 2, 3])
    link.close()
  })

  it('releases drained bytes and closes once when a backlog cannot be kept intact', () => {
    const { link, deliver, closes } = channel()
    let count = 0
    let ended = 0
    link.onMessage(() => {
      count++
    })
    link.onClose(() => {
      ended++
    })
    const frame = new Uint8Array(32 * 1024)
    const burst = () => {
      link.pause()
      for (let i = 0; i < 1024; i++) deliver(frame)
    }
    burst()
    link.resume()
    expect(count).toBe(1024)
    burst()
    expect(closes()).toBe(0)
    deliver(Uint8Array.of(5))
    link.resume()
    link.close()
    expect(closes()).toBe(1)
    expect(ended).toBe(1)
    expect(count).toBe(1024)
  })
})
