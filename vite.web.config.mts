// The web client's build: the renderer for a browser, with its own entry that reaches the host over
// the encrypted channel, into out/web/. The remote host serves it on its direct port. With
// `--mode hosted` it is the hosted build instead, into out/web-hosted/: signed in to a Tutti
// account, it reaches the hosts through the relay. `KETTU_ACCOUNT_URL` and `KETTU_RELAY_URL` point
// a development build of it at other copies of the services. With `--mode relay` it is the build a
// relay the owner runs serves, into out/web-relay/: no account, the relay is the page's own origin.
// With `--mode workspace`, the account service and relay share the page's origin in out/web-workspace/.

import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { defineConfig, normalizePath, type Plugin } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import { cn } from 'cn/vite'
import { pageRuntime } from './tools/build/page-runtime'
import { sandboxShim } from './tools/build/sandbox-shim'
import { webSandbox } from './tools/build/web-sandbox'
import { workspaceCatalog } from './tools/build/workspace-catalog'
import { tuttiCatalog } from './src/shared/workspace-brand'
import { integrity } from './tools/build/integrity'
import { pdfjsData } from './tools/build/pdfjs-data'
import { agentMarkNotice, standaloneThirdPartyNotices } from './tools/build/third-party-notices'
import { artifactFileType } from './src/shared/artifact-files'
import {
  ARTIFACT_PERMISSIONS_POLICY,
  SANDBOX_FRAME_PATHS,
  SANDBOX_SHELL_HTML,
  SANDBOX_VIEWER_PREFIX,
  sandboxFrameCsp,
} from './src/shared/artifact-policy'

const source = (file: string): string => fileURLToPath(new URL(file, import.meta.url))

// The page says hello with the version of Tutti it ships with, as the desktop app does.
const { version } = JSON.parse(readFileSync(source('package.json'), 'utf8')) as { version: string }

// The page links the renderer's sources above the root as `../src/`. A build resolves them as files,
// but in the dev server the browser resolves them against the root first, so they go through
// Vite's /@fs/ prefix there instead.
const devSourceLinks = (): Plugin => ({
  name: 'kettu-web-dev-source-links',
  apply: 'serve',
  transformIndexHtml: {
    order: 'pre',
    handler: (html) =>
      html.replaceAll(
        '"../src/',
        `"/@fs/${normalizePath(source('src/renderer/src/')).replace(/^\//, '')}`,
      ),
  },
})

// The relay's build reaches nothing but its own origin, which the page says itself too.
const relayPagePolicy = (): Plugin => ({
  name: 'kettu-web-relay-csp',
  transformIndexHtml: () => [
    {
      tag: 'meta',
      attrs: {
        'http-equiv': 'Content-Security-Policy',
        content: [
          "default-src 'self'",
          "script-src 'self'",
          "style-src 'self' 'unsafe-inline'",
          "img-src 'self' data: blob:",
          "media-src 'self' data: blob:",
          "font-src 'self' data:",
          "connect-src 'self'",
          "frame-src 'self'",
          "worker-src 'self' blob:",
          "object-src 'none'",
          "base-uri 'none'",
          "form-action 'none'",
        ].join('; '),
      },
      injectTo: 'head-prepend',
    },
  ],
})

export default defineConfig(({ mode }) => {
  const hosted = mode === 'hosted'
  const workspace = mode === 'workspace'
  const relay = mode === 'relay'
  const webVersion = workspace
    ? (process.env.TUTTI_DAEMON_BUILD_VERSION ?? process.env.KETTU_DAEMON_BUILD_VERSION ?? version)
    : version
  const virtualFrames = hosted || relay || workspace
  const sameOrigin = relay || workspace
  return {
    root: source('src/renderer/web'),
    publicDir: workspace ? 'workspace-public' : 'public',
    define: {
      __KETTU_VERSION__: JSON.stringify(webVersion),
      __KETTU_HOSTED__: JSON.stringify(hosted),
      __KETTU_RELAY_BUILD__: JSON.stringify(relay),
      __KETTU_WORKSPACE__: JSON.stringify(workspace),
      __KETTU_ACCOUNT_URL__: JSON.stringify(hosted ? (process.env.KETTU_ACCOUNT_URL ?? '') : ''),
      __KETTU_RELAY_URL__: JSON.stringify(hosted ? (process.env.KETTU_RELAY_URL ?? '') : ''),
      __KETTU_REGION_KEYS__: JSON.stringify(hosted ? (process.env.KETTU_REGION_KEYS ?? '') : ''),
    },
    resolve: {
      alias: [
        ...(workspace
          ? [
              {
                find: '@renderer/lib/locale-resources',
                replacement: source('src/renderer/src/web/workspace/locale-resources.ts'),
              },
            ]
          : []),
        { find: '@shared', replacement: source('src/shared') },
        { find: '@renderer', replacement: source('src/renderer/src') },
        // The shadcn CLI imports cn from the package; give it the theme-aware instance.
        { find: /^cn$/, replacement: source('src/renderer/src/lib/utils.ts') },
      ],
    },
    // The renderer's build writes the same tables; both read the renderer's sources.
    plugins: [
      workspace && workspaceCatalog(source('src/shared/locales'), tuttiCatalog),
      workspace && {
        name: 'kettu-workspace-entry',
        transformIndexHtml: {
          order: 'pre',
          handler: (html) => {
            const icon = '/assets/tutti-83b92370.png'
            return html
              .replace('../src/web/main.tsx', '../src/web/workspace/entry.tsx')
              .replace(/<link rel="icon"[^>]+>\s*/g, '')
              .replace(
                /<link rel="apple-touch-icon"[^>]+>/,
                `<link rel="icon" href="${icon}" type="image/png" />
                 <link rel="apple-touch-icon" href="${icon}" />`,
              )
              .replace('/manifest.webmanifest', '/workspace/manifest.json')
          },
        },
      },
      workspace && {
        name: 'tutti-workspace-preloads',
        apply: 'build',
        transformIndexHtml(html, { bundle }) {
          // Fetch the account UI with the entry, without making session lookup wait for React.
          if (!bundle) return
          const seen = new Set<string>()
          function dependencies(name: string) {
            const id = normalizePath(source('src/renderer/src/web/workspace/' + name + '.tsx'))
            const entry = Object.values(bundle ?? {}).find(
              (item) => item.type === 'chunk' && item.facadeModuleId === id,
            )
            const files: string[] = []
            function visit(file: string): void {
              const chunk = bundle?.[file]
              if (chunk?.type !== 'chunk' || seen.has(file) || html.includes(`"/${file}"`)) return
              seen.add(file)
              files.push(file)
              chunk.imports.forEach(visit)
            }
            if (entry) visit(entry.fileName)
            return files
          }
          const preload = (file: string) => ({
            tag: 'link',
            attrs: { rel: 'modulepreload', crossorigin: true, href: '/' + file },
          })
          const account = dependencies('account-page')
          // Inert until authentication succeeds. Warm large dependencies while the selected
          // language downloads, without evaluating the renderer before translations are ready.
          const workspace = dependencies('start').filter((file) => {
            const chunk = bundle[file]
            return chunk?.type === 'chunk' && chunk.code.length >= 16 * 1024
          })
          return [
            ...account.map(preload),
            {
              tag: 'template',
              attrs: { id: 'workspace-preloads' },
              children: workspace.map(preload),
            },
          ]
        },
      },
      devSourceLinks(),
      react(),
      tailwindcss(),
      cn({ full: true, out: 'src/lib/cn-tables.ts', cwd: source('src/renderer') }),
      // The daemon's package ships the web client too.
      standaloneThirdPartyNotices(source('.'), [], [agentMarkNotice(source('.'))]),
      pageRuntime(source('src/shared/artifact-runtime/runtime.ts')),
      sandboxShim(source('src/renderer/src/web/sandbox-shim.ts')),
      ...(virtualFrames
        ? [
            webSandbox({
              viewersDir: source('out/viewers'),
              frames: {
                [SANDBOX_FRAME_PATHS.default]: sandboxFrameCsp('default'),
                [SANDBOX_FRAME_PATHS.strict]: sandboxFrameCsp('strict'),
                [SANDBOX_FRAME_PATHS.viewer]: sandboxFrameCsp('viewer'),
              },
              shellHtml: SANDBOX_SHELL_HTML,
              permissionsPolicy: ARTIFACT_PERMISSIONS_POLICY,
              viewerPrefix: SANDBOX_VIEWER_PREFIX,
              mimeType: artifactFileType,
            }),
          ]
        : []),
      pdfjsData(),
      ...(virtualFrames ? [integrity()] : []),
      ...(sameOrigin ? [relayPagePolicy()] : []),
    ],
    server: {
      // A dev server beside the app: the channel and the artifact frames go on to the host's direct
      // port. The page's Origin and Host stay this server's, so the host's Origin check holds.
      proxy:
        !hosted && !workspace && process.env.KETTU_WEB_HOST
          ? {
              '/channel': { target: process.env.KETTU_WEB_HOST, ws: true },
              '/frame/': { target: process.env.KETTU_WEB_HOST },
            }
          : undefined,
    },
    build: {
      outDir: source(
        workspace
          ? 'out/web-workspace'
          : hosted
            ? 'out/web-hosted'
            : relay
              ? 'out/web-relay'
              : 'out/web',
      ),
      emptyOutDir: true,
      minify: true,
    },
  }
})
