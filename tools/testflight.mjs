// Sends a build uploaded to App Store Connect to a TestFlight group: waits for it to be processed,
// sets its What to Test, adds it to the group and, for an external group, submits it for Beta App
// Review. On Node.js 24.2 or later, from this repository's root:
//
//   node tools/testflight.mjs [--group Public] [--version 0.0.9] [--build 5] \
//     [--notes en-US=notes.en.txt --notes zh-Hans=notes.zh.txt] [--distribute-only] [--dry-run]
//
// Without --build it takes the newest build of the version, waiting for one the group lacks.
// With --distribute-only it takes exactly the build --build names, already uploaded and processed,
// and otherwise stops at once without changing anything.
// It signs in with an App Store Connect API key: the newest key file in
// ~/.appstoreconnect/private_keys, or ASC_KEY_PATH and ASC_KEY_ID. An individual key needs nothing
// else; a team key also needs ASC_ISSUER_ID.

import { createPrivateKey, sign } from 'node:crypto'
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { basename, join, resolve } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'
import { parseArgs } from 'node:util'

import { readNotes } from './testflight-notes.mjs'

const BUNDLE_ID = 'sh.kettu.ios'
const API = 'https://api.appstoreconnect.apple.com'
const POLL_MS = 30_000
const WAIT_MS = 60 * 60_000
// App Store Connect names a team key's file AuthKey_<id>.p8 and an individual key's ApiKey_<id>.p8.
const KEY_FILE = /^(?:Auth|Api)Key_(\w+)\.p8$/

function apiKey() {
  let path = process.env.ASC_KEY_PATH
  if (!path) {
    const dir = join(homedir(), '.appstoreconnect', 'private_keys')
    const files = existsSync(dir)
      ? readdirSync(dir)
          .filter((name) => KEY_FILE.test(name))
          .map((name) => join(dir, name))
          .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)
      : []
    if (files.length === 0) throw new Error(`No API key file in ${dir} and no ASC_KEY_PATH`)
    path = files[0]
  }
  const id = process.env.ASC_KEY_ID ?? basename(path).match(KEY_FILE)?.[1]
  if (!id) throw new Error(`Set ASC_KEY_ID: ${basename(path)} does not name its key`)
  return { id, privateKey: createPrivateKey(readFileSync(path)) }
}

function token(key) {
  const now = Math.floor(Date.now() / 1000)
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url')
  const issuer = process.env.ASC_ISSUER_ID
  // An individual key has no issuer; App Store Connect rejects tokens living over 20 minutes.
  const claims = {
    ...(issuer ? { iss: issuer } : { sub: 'user' }),
    iat: now - 60,
    exp: now + 600,
    aud: 'appstoreconnect-v1',
  }
  const body = `${encode({ alg: 'ES256', kid: key.id, typ: 'JWT' })}.${encode(claims)}`
  const signature = sign('sha256', Buffer.from(body), {
    key: key.privateKey,
    dsaEncoding: 'ieee-p1363',
  })
  return `${body}.${signature.toString('base64url')}`
}

const connect = (key) => async (method, path, body) => {
  const response = await fetch(path.startsWith('https:') ? path : `${API}${path}`, {
    method,
    headers: {
      authorization: `Bearer ${token(key)}`,
      ...(body ? { 'content-type': 'application/json' } : {}),
    },
    body: body && JSON.stringify(body),
  })
  if (!response.ok) {
    const text = await response.text()
    const errors = (() => {
      try {
        return JSON.parse(text).errors.map((error) => `${error.title}: ${error.detail}`).join('; ')
      } catch {
        return text
      }
    })()
    throw new Error(`${method} ${path.replace(API, '')}: ${response.status} ${errors}`)
  }
  return response.status === 204 ? null : response.json()
}

function marketingVersion() {
  const project = readFileSync(
    resolve(import.meta.dirname, '../Kettu.xcodeproj/project.pbxproj'),
    'utf8',
  )
  const versions = new Set(
    [...project.matchAll(/MARKETING_VERSION = ([^;]+);/g)].map((match) => match[1]),
  )
  if (versions.size !== 1)
    throw new Error(`Expected one MARKETING_VERSION, found ${[...versions].join(', ') || 'none'}`)
  return [...versions][0]
}

/// The build to give out again: the one of just this version and number, processed and not expired.
/// Throws what is in the way, as nothing else may be given out in its place.
export function pickUploaded(page, version, number) {
  const name = `${version} (${number})`
  const versions = new Map(
    (page.included ?? [])
      .filter((item) => item.type === 'preReleaseVersions')
      .map((item) => [item.id, item.attributes.version]),
  )
  // Checked again here, so that a filter that takes more than asked gives out no other build.
  const builds = page.data.filter(
    (build) =>
      build.attributes.version === number &&
      versions.get(build.relationships?.preReleaseVersion?.data?.id) === version,
  )
  if (builds.length === 0)
    throw new Error(
      `App Store Connect has no build ${name}. Nothing was changed. Check the version and the number; a build uploaded minutes ago may not be listed yet.`,
    )
  if (builds.length > 1)
    throw new Error(`App Store Connect has ${builds.length} builds ${name}. Nothing was changed.`)
  const { processingState, expired } = builds[0].attributes
  if (processingState === 'PROCESSING')
    throw new Error(
      `App Store Connect is still processing ${name}. Nothing was changed. Run this again once it is done.`,
    )
  if (processingState !== 'VALID')
    throw new Error(`${name} is ${processingState} and cannot be given out. Nothing was changed.`)
  if (expired) throw new Error(`${name} has expired and cannot be given out. Nothing was changed.`)
  return builds[0]
}

/// Sets a build's notes and gives it to the group through `api`. `args` are the command's options,
/// with `version` and the `notes` already read.
export async function distribute(api, args, log = console.log) {
  const { version, notes, dryRun } = args
  if (args.distributeOnly && !args.build)
    throw new Error('--distribute-only needs --build, the number of the build already uploaded')

  async function all(path) {
    const items = []
    for (let next = path; next; ) {
      const page = await api('GET', next)
      items.push(...page.data)
      next = page.links?.next
    }
    return items
  }

  async function change(label, method, path, body) {
    log(dryRun ? `Would ${label[0].toLowerCase()}${label.slice(1)}` : label)
    return dryRun ? null : api(method, path, body)
  }

  const q = encodeURIComponent

  const app = (await api('GET', `/v1/apps?filter[bundleId]=${BUNDLE_ID}`)).data[0]
  if (!app) throw new Error(`No app ${BUNDLE_ID} in App Store Connect`)
  const group = (
    await api('GET', `/v1/betaGroups?filter[app]=${app.id}&filter[name]=${q(args.group)}`)
  ).data.find((candidate) => candidate.attributes.name === args.group)
  if (!group) throw new Error(`No TestFlight group named ${args.group}`)
  const groupBuilds = new Set(
    (await all(`/v1/betaGroups/${group.id}/relationships/builds?limit=200`)).map((item) => item.id),
  )

  async function findBuild() {
    const filter = `filter[app]=${app.id}&filter[preReleaseVersion.version]=${q(version)}`
    const number = args.build ? `&filter[version]=${q(args.build)}` : ''
    const build = (await api('GET', `/v1/builds?${filter}${number}&sort=-uploadedDate&limit=1`))
      .data[0]
    // The newest build already being in the group means the new upload has not shown up yet.
    return !args.build && build && groupBuilds.has(build.id) ? undefined : build
  }

  async function uploadedBuild() {
    const filter = `filter[app]=${app.id}&filter[preReleaseVersion.version]=${q(version)}`
    const number = `filter[version]=${q(args.build)}`
    return pickUploaded(
      await api('GET', `/v1/builds?${filter}&${number}&include=preReleaseVersion&limit=10`),
      version,
      args.build,
    )
  }

  let build = args.distributeOnly ? await uploadedBuild() : undefined
  for (const deadline = Date.now() + WAIT_MS; !args.distributeOnly; await sleep(POLL_MS)) {
    build = await findBuild()
    const state = build?.attributes.processingState
    const name = build && `${version} (${build.attributes.version})`
    if (state === 'VALID') break
    if (state === 'FAILED' || state === 'INVALID') throw new Error(`${name} is ${state}`)
    const waiting = build
      ? `${name} is ${state}`
      : `No ${args.build ? `build ${args.build}` : 'new build'} of ${version} yet`
    if (dryRun || Date.now() > deadline) throw new Error(waiting)
    log(`${waiting}, checking again in ${POLL_MS / 1000} s`)
  }
  const name = `${version} (${build.attributes.version})`
  log(`Build ${name}, uploaded ${build.attributes.uploadedDate}`)

  const localizations = await all(`/v1/builds/${build.id}/betaBuildLocalizations`)
  for (const { locale, whatsNew } of notes) {
    const current = localizations.find((item) => item.attributes.locale === locale)
    if (current?.attributes.whatsNew === whatsNew) {
      log(`What to Test (${locale}) is already set`)
    } else if (current) {
      await change(`Set What to Test (${locale})`, 'PATCH', `/v1/betaBuildLocalizations/${current.id}`, {
        data: { type: 'betaBuildLocalizations', id: current.id, attributes: { whatsNew } },
      })
    } else {
      await change(`Add What to Test (${locale})`, 'POST', '/v1/betaBuildLocalizations', {
        data: {
          type: 'betaBuildLocalizations',
          attributes: { locale, whatsNew },
          relationships: { build: { data: { type: 'builds', id: build.id } } },
        },
      })
    }
  }

  if (groupBuilds.has(build.id)) {
    log(`${name} is already in ${args.group}`)
  } else {
    await change(`Add ${name} to ${args.group}`, 'POST', `/v1/builds/${build.id}/relationships/betaGroups`, {
      data: [{ type: 'betaGroups', id: group.id }],
    })
  }

  if (!group.attributes.isInternalGroup) {
    const submission = (await api('GET', `/v1/betaAppReviewSubmissions?filter[build]=${build.id}`))
      .data[0]
    if (submission) {
      log(`Beta App Review: ${submission.attributes.betaReviewState}`)
    } else {
      const created = await change('Submit for Beta App Review', 'POST', '/v1/betaAppReviewSubmissions', {
        data: {
          type: 'betaAppReviewSubmissions',
          relationships: { build: { data: { type: 'builds', id: build.id } } },
        },
      })
      if (created) log(`Beta App Review: ${created.data.attributes.betaReviewState}`)
    }
    const detail = await api('GET', `/v1/builds/${build.id}/buildBetaDetail`)
    log(`External testing: ${detail.data.attributes.externalBuildState}`)
  }
}

async function main() {
  const { values } = parseArgs({
    options: {
      group: { type: 'string', default: 'Public' },
      version: { type: 'string' },
      build: { type: 'string' },
      notes: { type: 'string', multiple: true, default: [] },
      'distribute-only': { type: 'boolean', default: false },
      'dry-run': { type: 'boolean', default: false },
    },
  })
  // First, as App Store Connect refuses bad notes only after the build was found.
  const notes = readNotes(values.notes)
  await distribute(connect(apiKey()), {
    group: values.group,
    version: values.version ?? marketingVersion(),
    build: values.build,
    notes,
    distributeOnly: values['distribute-only'],
    dryRun: values['dry-run'],
  })
}

if (import.meta.main) await main()
