// Entry of the `kettu` CLI under Node.js, built into out/daemon/main.cjs beside the hosts' bundles.

import os from 'node:os'
import path from 'node:path'
import { DATA_ENV } from './paths'

function prepareHome(): void {
  try {
    os.homedir()
    return
  } catch {
    // Containers can run with a UID that has no passwd entry.
    const data = process.env[DATA_ENV]?.trim()
    if (data && path.isAbsolute(data)) {
      process.env.HOME = path.resolve(data)
      return
    }
    process.stderr.write(
      `Tutti: Could not determine the home folder. Set HOME or ${DATA_ENV} to an absolute path.\n`,
    )
    process.exit(1)
  }
}

// The shared logger and hosts can read the home folder while their modules load.
prepareHome()
void import('./cli')
  .then(({ main }) => main(process.argv.slice(2), __dirname))
  .then((code) => {
    process.exitCode = code
    // A host that did not exit cannot keep the CLI alive.
    setTimeout(() => process.exit(code), 2000).unref()
  })
