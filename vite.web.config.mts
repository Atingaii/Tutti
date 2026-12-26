// The web client's build: the renderer for a browser, with its own entry that reaches the host over
// the encrypted channel, into out/web/. The remote host serves it on its direct port. With
// `--mode hosted` it is the hosted build instead, into out/web-hosted/: signed in to a Tutti
// account, it reaches the hosts through the relay. `KETTU_ACCOUNT_URL` and `KETTU_RELAY_URL` point
// a development build of it at other copies of the services. With `--mode relay` it is the build a
// relay the owner runs serves, into out/web-relay/: no account, the relay is the page's own origin.
// With `--mode workspace`, the account service and relay share the page's origin in out/web-workspace/.

import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { defineConfig, normalizePath, type Plugin, type Rolldown } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import { cn } from 'cn/vite'
import { pageRuntime } from './tools/build/page-runtime'
import { sandboxShim } from './tools/build/sandbox-shim'
import { webSandbox } from './tools/build/web-sandbox'
import { workspaceCatalog } from './tools/build/workspace-catalog'
import { tuttiCatalog, tuttiText } from './src/shared/workspace-brand'
import { integrity } from './tools/build/integrity'
import { pdfjsData } from './tools/build/pdfjs-data'
import { themeIcons } from './tools/build/theme-icons'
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

// Group static imports needed by exactly the same startup entries. Following
// dynamic imports here would also fetch editors and viewers at sign-in.
function workspaceChunks(): Rolldown.OutputOptions {
  const entries = [
    'web/workspace/entry.tsx',
    'web/workspace/account-page.tsx',
    'web/workspace/management-page.tsx',
    'web/workspace/prepare.ts',
    'web/workspace/locale-resources.ts',
    'web/workspace/start.tsx',
    'web/launch.ts',
    'web/virtual-frames.ts',
    'app/bootstrap.ts',
    'app/render.tsx',
  ]
  const consumers = new Map<string, number>()
  return {
    // Modules read the browser bridge and current locale during evaluation.
    strictExecutionOrder: true,
    codeSplitting: {
      groups: [
        {
          debugName: 'workspace',
          includeDependenciesRecursively: false,
          name(id, context) {
            if (!consumers.size) {
              const visit = (file: string, bit: number) => {
                const mask = consumers.get(file) ?? 0
                if (mask & bit) return
                consumers.set(file, mask | bit)
                for (const dep of context.getModuleInfo(file)?.importedIds ?? []) visit(dep, bit)
              }
              entries.forEach((file, index) =>
                visit(normalizePath(source('src/renderer/src/' + file)), 1 << index),
              )
            }
            const mask = consumers.get(id)
            return mask && /\.[cm]?[jt]sx?$/.test(id) ? 'workspace-' + mask.toString(36) : null
          },
        },
      ],
    },
  }
}

// The page says hello with the version of Tutti it ships with, as the desktop app does.
const { version } = JSON.parse(readFileSync(source('package.json'), 'utf8')) as { version: string }

const escapeHtmlAttr = (value: string): string =>
  value.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;')

function workspaceLoadingAttrs(): string {
  const read = (locale: string): string => {
    const data = JSON.parse(
      readFileSync(source(`src/shared/locales/${locale}/web.json`), 'utf8'),
    ) as {
      workspace?: { auth?: { loading?: string } }
    }
    return tuttiText(data.workspace?.auth?.loading ?? '')
  }
  return `data-loading-en="${escapeHtmlAttr(read('en'))}" data-loading-zh="${escapeHtmlAttr(read('zh-CN'))}"`
}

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

// Only the workspace client also connects to managed relay paths.
const relayPagePolicy = (workspace: boolean): Plugin => ({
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
          workspace
            ? "connect-src 'self' wss://*.relay.sparkon.cn/v1/hosts/ https://*.relay.sparkon.cn/v1/ping"
            : "connect-src 'self'",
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
            const loadingAttrs = workspaceLoadingAttrs()
            return html
              .replace('../src/web/main.tsx', '../src/web/workspace/entry.tsx')
              .replace('<div id="root"></div>', `<div id="root" ${loadingAttrs}></div>`)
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
          const seenCss = new Set<string>()
          const chunks = Object.values(bundle).filter(
            (item): item is Extract<(typeof bundle)[string], { type: 'chunk' }> =>
              item.type === 'chunk',
          )
          function collect(
            modulePaths: readonly string[],
            options: { minDepBytes?: number; includeCss?: boolean } = {},
          ) {
            const { minDepBytes = 0, includeCss = false } = options
            const js: string[] = []
            const css: string[] = []
            function visit(file: string, direct: boolean): void {
              const chunk = bundle?.[file]
              if (chunk?.type !== 'chunk' || seen.has(file) || html.includes(`"/${file}"`)) return
              seen.add(file)
              if (direct || chunk.code.length >= minDepBytes) js.push(file)
              if (includeCss) {
                const importedCss = (chunk as { viteMetadata?: { importedCss?: Set<string> } })
                  .viteMetadata?.importedCss
                if (importedCss) {
                  for (const style of importedCss) {
                    if (!seenCss.has(style) && !html.includes(`"/${style}"`)) {
                      seenCss.add(style)
                      css.push(style)
                    }
                  }
                }
              }
              for (const dep of chunk.imports) visit(dep, false)
            }
            for (const modulePath of modulePaths) {
              const id = normalizePath(source(modulePath))
              const entry =
                chunks.find((item) => item.facadeModuleId === id) ??
                chunks.find((item) => id in item.modules)
              if (entry) visit(entry.fileName, true)
            }
            return { js, css }
          }
          const preloadJs = (file: string) => ({
            tag: 'link',
            attrs: { rel: 'modulepreload', crossorigin: true, href: '/' + file },
          })
          const preloadCss = (file: string) => ({
            tag: 'link',
            attrs: { rel: 'preload', as: 'style', crossorigin: true, href: '/' + file },
          })
          const account = collect(['src/renderer/src/web/workspace/account-page.tsx'])
          // Inert until authentication succeeds. Warm the shell chunks and stylesheet while the
          // selected language downloads, without evaluating renderer modules before i18n is ready.
          const shell = collect(
            [
              'src/renderer/src/web/workspace/prepare.ts',
              'src/renderer/src/web/workspace/locale-resources.ts',
              'src/renderer/src/web/workspace/start.tsx',
            ],
            { minDepBytes: 16 * 1024, includeCss: true },
          )
          // Inert until authenticated with at least one registered computer. Warms the connected
          // renderer chunks in parallel with presence and key checks without evaluating them early.
          const app = collect(
            [
              'src/renderer/src/web/launch.ts',
              'src/renderer/src/web/virtual-frames.ts',
              'src/renderer/src/app/bootstrap.ts',
              'src/renderer/src/app/render.tsx',
            ],
            { minDepBytes: 16 * 1024 },
          )
          // Vite prepends tags by default. Keep the charset before the expanded preload list.
          return [
            ...account.js.map(preloadJs),
            {
              tag: 'template',
              attrs: { id: 'workspace-preloads' },
              children: [...shell.css.map(preloadCss), ...shell.js.map(preloadJs)],
            },
            {
              tag: 'template',
              attrs: { id: 'workspace-app-preloads' },
              children: app.js.map(preloadJs),
            },
          ].map((tag) => ({ ...tag, injectTo: 'head' as const }))
        },
      },
      devSourceLinks(),
      themeIcons(source('.')),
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
      ...(sameOrigin ? [relayPagePolicy(workspace)] : []),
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
      ...(workspace && { rolldownOptions: { output: workspaceChunks() } }),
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
