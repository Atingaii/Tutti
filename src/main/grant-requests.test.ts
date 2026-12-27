import { expect, it, vi } from 'vitest'
import { GrantRequests } from './grant-requests'

it('settles a failed grant post and only fails requests still waiting on the host', async () => {
  const failure = vi.fn(() => new Error('Host down'))
  const grants = new GrantRequests(5_000, failure)

  const failedPost = grants.request(() => {
    throw new Error('Utility process exited')
  })
  const waiting = grants.request(() => true)
  const outcomes = Promise.allSettled([failedPost, waiting])
  grants.failAll()

  expect(await outcomes).toEqual([
    { status: 'rejected', reason: new Error('Host down') },
    { status: 'rejected', reason: new Error('Host down') },
  ])
  expect(failure).toHaveBeenCalledTimes(2)
})
