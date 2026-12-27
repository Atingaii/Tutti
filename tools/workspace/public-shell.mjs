// Print deployment inputs. No credentials or network access are needed.
const [stage, output] = process.argv.slice(2)
const host = 'tutti.sparkon.cn'
const lifetime = 90
const paths = ['/index.html']
if (stage === 'live') paths.push('/')
else if (stage !== 'trial') throw new Error('Expected trial or live')

function rule() {
  const allowed = paths.map((path) => JSON.stringify(path)).join(' ')
  const match = [
    `http.host eq "${host}"`,
    'ssl',
    'http.request.method in {"GET" "HEAD"}',
    `raw.http.request.uri in {${allowed}}`,
    'http.request.uri eq raw.http.request.uri',
    'not any(lower(http.request.headers.names[*])[*] in {"authorization" "cookie" "upgrade" "range"})',
  ]
  return {
    ref: 'tutti_public_shell_v1',
    description: 'Tutti public shell only (origin controls edge lifetime)',
    enabled: true,
    expression: `(${match.join(' and ')})`,
    action: 'set_cache_settings',
    action_parameters: {
      cache: true,
      edge_ttl: { mode: 'bypass_by_default' },
      browser_ttl: { mode: 'respect_origin' },
    },
  }
}

function origin() {
  // $request_uri retains arguments even after try_files resolves the document.
  const lines = [
    'map "$request_method:$request_uri:$http_authorization:$http_cookie:$http_range:$http_upgrade" $tutti_public_shell {',
    '    default "";',
  ]
  for (const path of paths) {
    for (const method of ['GET', 'HEAD']) {
      lines.push(`    "${method}:${path}::::" "public, max-age=${lifetime}, must-revalidate";`)
    }
  }
  return [...lines, '}'].join('\n')
}

switch (output) {
  case 'map':
    console.log(origin())
    break
  case 'rule':
    console.log(JSON.stringify(rule(), null, 2))
    break
  case 'purge':
    console.log(JSON.stringify({ files: paths.map((path) => `https://${host}${path}`) }, null, 2))
    break
  default:
    throw new Error('Expected map, rule or purge')
}
