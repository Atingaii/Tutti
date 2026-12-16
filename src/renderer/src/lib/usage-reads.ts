// Limit concurrent host RPCs even when the workspace has many computers.
// A change of scope stops pending work without cancelling another view's RPC.
export async function readUsageHosts<T>(
  hosts: T[],
  signal: AbortSignal,
  read: (host: T) => Promise<void>,
): Promise<void> {
  const queue = hosts.values()
  async function consume() {
    for (const host of queue) {
      signal.throwIfAborted()
      await read(host)
    }
  }
  await Promise.all(Array.from({ length: Math.min(3, hosts.length) }, consume))
}
