# Self-host the Tutti workspace

The account service owns the machine directory. Tutti Relay 0.1.8 verifies signed grants against
the account service. The workspace daemon uses the directory to authorize Noise keys. It refreshes
that authorization while connected and withdraws it after 20 seconds without a valid directory.

## Build a release

Use the same daemon version as the official runtime in `install.sh`. Refresh the bundled price
list before building the daemon. The usage worker prices historical requests locally when it
opens the database. It never sends usage data to the price provider.

```sh
node tools/usage/update-prices.mjs --if-changed
pnpm build:workspace
sh tools/workspace/pack.sh https://tutti.example.com /absolute/path/to/web-root
node tools/workspace/nginx-artifacts.mjs > /absolute/path/to/artifact-locations.conf
```

To include the [usage scanner](../../native/usage/README.md), [relay control worker](../../native/relay/README.md)
and [update helper](../../native/workspace-update/README.md), install Go 1.26 or later on the build machine.
Set `TUTTI_WORKSPACE_GO_HELPERS=1` when running `pack.sh` for each origin.
The build creates static Linux binaries for ARM64 and AMD64 and includes them in the signed archive.
The target machine needs no Go installation.
Omit the variable to keep the original JavaScript and curl paths.
The workspace still owns the usage database, verifies releases and decides when it can restart.
For the optional [account service worker](../../native/account/README.md), build and configure
the executable on the account server only.

For remote desktop video packet acceleration in the daemon and desktop main process, use
Rust 1.85 or later with the `wasm32-unknown-unknown` target. Before building, run the following
commands in the same shell.

```sh
sh native/rd-video/build.sh out/native
export TUTTI_RD_VIDEO_WASM="$PWD/out/native/rd-video.wasm"
```

The browser uses the incremental TypeScript decoder. Node builds use it too when the module
is omitted or unavailable. These choices leave the video codecs and access checks intact.

For automatic updates, generate an Ed25519 signing key once on a protected release machine.
Keep it outside the repository and web root, with a secure backup. Set the following environment
variable before running `pack.sh` on this and subsequent builds.

```sh
umask 077
openssl genpkey -algorithm ED25519 -out /private/path/release.key
export TUTTI_WORKSPACE_SIGNING_KEY=/private/path/release.key
```

For a root-owned key, `TUTTI_WORKSPACE_SIGN_AS_ROOT=1` uses `sudo -n openssl` for key operations.
Build into a fresh staging directory. Publish the installer, detached signature and matching
hashed archive together in one atomic web root switch. The signed revision is the Unix timestamp
in seconds. Wait at least one second between releases and keep the clock accurate. To roll back
the package, publish the previous code with a newer signed revision. Without a key, a build
supports manual installation only.

Set the site root to the resulting web directory. Serve `/workspace/install.sh` and its `.sig` with
`Cache-Control: no-store`. Include the generated artifact locations in the HTTPS server block.
Keep the private account database outside the web root.
The join command checks the signed official runtime and keeps it under
`~/.local/share/tutti/runtime`. Standalone Tutti installations keep their own runtime.
Worktree management requires Git with `worktree list --porcelain -z`, such as Git 2.35 or later.

Run `account-service.mjs` with Node.js 22 or later. Set `TUTTI_WORKSPACE_ORIGIN` to the public HTTPS
origin and `TUTTI_WORKSPACE_STORE` to a database path in a private state directory. Give the account
service and the Relay the same random `KETTU_RELAY_VERIFY_SECRET`. Keep it in files readable only by
the service operator. To apply per-client limits behind Nginx, bind the account service on a private
Unix socket with `TUTTI_WORKSPACE_NGINX_SOCKET`. Have Nginx overwrite `X-Real-IP` on that socket.

Set the Relay's public URL to the same origin. Set `KETTU_RELAY_VERIFY_URL` to a local proxy for
`GET /internal/verify`. Proxy the workspace Relay paths below `/workspace/relay/` to the Relay.
Strip that prefix and forward WebSocket upgrades. Proxy `/api/` to the account service. Keep
`/internal/verify` on the local listener. Check discovery and sync requests at the proxy with
`auth_request` too, so those HTTP requests use current grants even during the Relay's verifier
cache window.

The example deployment runs `kettu-workspace-accounts` and `kettu-workspace-relay` as systemd
services. Nginx uses port 8799 for the workspace Relay. Port 8798 and the public `/v1` routes
continue to carry the original Relay. Serve the same workspace `index.html` at the account routes
before falling back to the original Relay. The browser selects `/login`, `/register` or
`/forgot-password` for a visitor and `/` for a signed-in user. A saved `/pair` bookmark opens the account. Only a valid
pairing link with its original fragment or an explicit `/pair?legacy=1` opens the legacy client.
The fragment must stay in the browser. Avoid logging query strings or request bodies with secrets.

Packaging precompresses large assets for both Brotli and gzip. In the Nginx HTTP context,
select Brotli only when the browser accepts it. Keep the encoding in the cache key with
`Vary`. Disable dynamic gzip for the precompressed types to avoid encoding them twice.

```nginx
map $http_accept_encoding $tutti_br {
    default "";
    "~*(?:^|,)\s*br\s*(?:;\s*q\s*=\s*(?:1(?:\.0{1,3})?|0\.(?=[0-9]{1,3}\s*(?:,|$))0*[1-9][0-9]*))?\s*(?:,|$)" .br;
}

map $uri $tutti_content_encoding {
    default "";
    ~\.br$ br;
}
```

On Nginx 1.25.1 or newer, enable `http2 on` in the HTTPS server block for concurrent
asset downloads. Keep HTTP/1.1 and the existing Upgrade headers for the WebSocket proxy.
On a computer that also runs the workspace origin, the [local route](../../native/relay/README.md)
can avoid a trip through the public edge for its own roster and relay connections.

In the HTTPS server block, revalidate the public HTML on each visit. Only the hashed assets
are immutable. Keep account responses and installation files out of browser caches.

```nginx
location ~ ^/(login|register|forgot-password|admin|market)/$ { return 302 /$1; }

location ~ ^/(?:login|register|forgot-password|admin|market|pair/?|pair\.html|index\.html)?$ {
    charset utf-8;
    add_header Cache-Control "no-cache" always;
    add_header Content-Security-Policy "frame-ancestors 'none'" always;
    add_header Cross-Origin-Opener-Policy "same-origin" always;
    add_header Cross-Origin-Resource-Policy "same-origin" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header Strict-Transport-Security "max-age=31536000" always;
    add_header X-Frame-Options "DENY" always;
    add_header X-Content-Type-Options nosniff always;
    try_files /index.html =404;
}

location /assets/ {
    gzip on;
    gzip_static on;
    gzip_min_length 1024;
    gzip_types application/javascript text/javascript text/css application/wasm image/svg+xml;
    add_header Vary Accept-Encoding always;
    add_header Content-Encoding $tutti_content_encoding;
    add_header Cache-Control "public, max-age=31536000, immutable";
    add_header X-Content-Type-Options nosniff always;
    try_files $uri @legacy_kettu;

    # Leave the worker to the generated location that sets Service-Worker-Allowed.
    location ~ ^/assets/(?!media-worker-).+\.js$ {
        gzip off;
        types { application/javascript js br; }
        try_files $uri$tutti_br $uri @legacy_kettu;
    }
    location ~ \.css$ {
        gzip off;
        types { text/css css br; }
        try_files $uri$tutti_br $uri @legacy_kettu;
    }
    location ~ \.wasm$ {
        gzip off;
        types { application/wasm wasm br; }
        try_files $uri$tutti_br $uri @legacy_kettu;
    }
}
```

Here `@legacy_kettu` proxies historical assets to port 8798. Keep the generated worker and
artifact locations. Keep old hashed assets during a rollout for open tabs. Use a private SQLite
backup before updating the account service. The service adds an issuer column to existing
enrollment tables on startup. Reissue any unused commands created before that update. Signing out
cancels commands issued in that session. Changing the password cancels all unused commands,
replaces the current cookie and signs out all other sessions. Revoke a computer separately to
withdraw its access. The owner binding remains reserved even after revocation.

### Optional Cloudflare caching for the public shell

The public HTML is a static file. It contains no account, machine or session data.
Keep the origin and browser on `Cache-Control: no-cache`. A Cloudflare Cache Rule
can additionally cache anonymous requests at the edge without running a Worker.
Use this only for a static shell on a proxied site. The generator targets
`tutti.sparkon.cn`. Review the host before using it elsewhere.

```sh
node tools/workspace/public-shell.mjs trial map
node tools/workspace/public-shell.mjs trial rule
node tools/workspace/public-shell.mjs trial purge
```

1. Put the generated map in the Nginx HTTP context. Add
   `add_header Cloudflare-CDN-Cache-Control $tutti_public_shell;` beside the
   existing HTML cache header. Check `nginx -t` before reloading. Only matching
   requests receive a 90-second edge lifetime. Keep the origin headers in effect
   and do not override the TTL in the rule.
2. Append the generated rule to the zone's `http_request_cache_settings` phase.
   On later runs update the single rule identified by `tutti_public_shell_v1`.
   Leave every other rule intact. The trial covers only `/index.html`, so `/`
   remains a control. Both documents must have the same SHA-256 after decoding.
3. Alternate the two URLs from each target network. Check total time, time after
   TLS to first byte, status, cache status and connection reuse. Repeat GETs of
   the anonymous trial URL at one location should return `HIT`. Requests with a
   cookie, authorization, query, range or upgrade must bypass this rule. Check
   that login pages, account requests, the relay and installers remain uncached.
4. After verifying the benefit, repeat with `live` for both URLs. On release
   or rollback, send the generated purge body to the zone's purge endpoint
   after switching the origin. Check both served hashes and their referenced
   assets before retiring anything. Keep older hashed chunks for open tabs.

To disable the trial, disable only its rule, purge the two URLs and confirm
that both return the current origin file without an edge hit. Remove the
extra header and map together, validate Nginx and reload. Never purge the zone.

## Account sign-in

The service enables each provider when its server-side pair is present. Load credentials
through the account service's protected environment file and never bundle it into the site.
Use separate registrations for test and production. Keep callbacks on the canonical origin.

| Provider | Configuration                                          | Callback path                          |
| -------- | ------------------------------------------------------ | -------------------------------------- |
| GitHub   | `TUTTI_GITHUB_CLIENT_ID`, `TUTTI_GITHUB_CLIENT_SECRET` | `/api/workspace/oauth/github/callback` |
| Google   | `TUTTI_GOOGLE_CLIENT_ID`, `TUTTI_GOOGLE_CLIENT_SECRET` | `/api/workspace/oauth/google/callback` |

Google desktop uses `TUTTI_GOOGLE_DESKTOP_ID` and `TUTTI_GOOGLE_DESKTOP_SECRET` with loopback
and PKCE. Android uses `TUTTI_GOOGLE_ANDROID_ID` for the signed APK and the web client as
the ID token audience. The mobile browser option requires the short-lived code shown after
approval. The code only works with the initiating app's proof. Verify Google branding with
`/workspace/about.html` and `/workspace/privacy.html`.

Sign in with the existing password to link identities. An email match never joins accounts.
Provider-only users can set a password through email recovery. Disabling sign-in or rotating
a credential requires restarting the account service. Outstanding requests expire on restart.
Retain the account database, sessions and signing keys across deployment.

The web client imports the first available linked photo when no avatar has been chosen.
GitHub uses the stored numeric user ID. Older Google links need a Google sign-in to supply
a photo address. The account service needs outbound HTTPS to `avatars.githubusercontent.com`
and Google profile photo hosts on `googleusercontent.com`. Failed imports never block sign-in.
Allow same-origin BroadcastChannel messages for the optional binding popup. Browsers that
block popups can complete the flow in the current tab.

## Regional relays

Keep the primary origin for accounts, pairing, sync, webhooks and the default data route.
A regional failure does not require pairing again. A failed WebSocket reconnects through the
remaining routes. An established stream cannot move between sockets without a reconnect.
The account service and its database remain necessary for new grants and the 20-second
authorization lease. Regional nodes alone do not protect against an account service outage.

### Add a server

1. Prepare a Linux x86-64 or ARM64 host with systemd, Bash, Python 3.8+, curl,
   sha256sum and a root shell or sudo. Keep its clock synchronized. For IP mode, forward
   **TCP 443** on a stable, publicly routable IPv4 address directly to this server. Leave
   the port free. A TLS-terminating CDN, another listener or carrier-grade NAT without a
   forwarded port will prevent verification. There is no DNS, port 80 or UDP requirement.
2. Under **Admin > Relays > Add relay**, leave the defaults and generate an install
   command. Run the entire command on that server. An example with a placeholder follows.

   ```sh
   curl -fsSL https://tutti.sparkon.cn/workspace/relay.sh | bash -s -- YOUR_SINGLE_USE_TICKET
   ```

   Keep it private, including shell history. Tickets expire after ten minutes and can
   enroll only once. The workspace detects the connecting IPv4 through its trusted
   reverse proxy. If inbound and outbound addresses differ, select **Specify public IPv4**
   before generating the command. **Use a domain** remains available for DNS-only
   records under `relay.sparkon.cn` and requires TCP 80 and 443. A machine that already
   has Tutti Relay stays intact. Remove an expired pending record before trying again.

3. Running the installer opts into the [Let's Encrypt subscriber agreement](https://letsencrypt.org/repository/).
   The first successful local TLS probe activates the node. IP issuance uses the
   [shortlived profile](https://letsencrypt.org/docs/profiles/) with TLS-ALPN-01. It may
   take several minutes. Check `systemctl status tutti-relay.service tutti-relay-report.timer`
   and `journalctl -u tutti-relay -u tutti-relay-report`. Check
   `curl -i https://PUBLIC_IPV4/v1/ping` externally for HTTP 204. The certificate renews
   while still valid, without disconnecting established clients. A report normally arrives
   every 25 to 28 seconds. Missing metrics can indicate a kernel without service IP
   accounting or missing `ss`.
4. Updated workspace hosts join each enabled node independently on a roster refresh.
   Existing installations stay usable on the primary until their normal update. A user
   can set a preference for new connections in the web computer list. Keep automatic
   selection for most users. A client races eligible paths in order, cancels losers and
   keeps the winning connection. Host presence expires after 20 seconds. Heartbeat age
   affects preference separately, so a missed report need not disconnect a working route.
5. Set **Maintenance** to stop offering a node for new client connections while retaining
   its host registrations. Confirm another route works before disabling the node. Check the
   active connection count on updated hosts. An unknown count does not mean zero. Disable
   the node to stop host registrations, then remove
   the enrollment if retiring it. Removal stops new grants and future reports. It does not
   uninstall remote software. Stop it with
   `sudo systemctl disable --now tutti-relay-report.timer tutti-relay.service` and retire
   its DNS record. Protect the private account database backups, which hold node signing
   keys. Each regional relay receives its own verification key and a report-only secret.

With multiple relays, automatic selection uses both the client and host legs when
available, plus the reported load. Live encrypted round trips and recent disconnects
guide subsequent comparisons. Primary and regional relay connections can coexist.
The selected endpoint is specific to a client and computer pair. Preferences, explicit
ordering and fixed choices are stored locally per account. Fixed choices disable relay
fallback. The **Bulk** setting gives separate file downloads a preferred route in
automatic mode. Managed file transfers use authenticated relay connections.
If the bulk connection fails, the transfer can use the current application connection.

### Enable shared connections on the primary relay

A bound computer initiates outbound HTTPS and WSS connections. A compatible primary
can carry several authenticated clients over its signed-in WSS connection. Each
client authenticates the computer separately. Messages stay encrypted end to end.
The workspace keeps separate connections to eligible regional relays. Closing one
browser leaves other clients connected. Losing the primary connection can interrupt
all clients that share it.

Managed workspaces disable peer discovery, direct listeners, WebRTC negotiation,
and general port forwarding. These restrictions also apply during fallback.
The remote terminal and coding agents still run commands with the user's local
permissions. Confirm your organization's remote access and data policies before
enrolling a computer.

Use Go 1.27.5, Python 3, and GNU tar to build the standalone service. Run the commands
from the Tutti checkout. The build verifies the [original dual-origin source](https://tutti.sparkon.cn/workspace/relay-source-0.1.8.tar.gz)
and [Kettu relay 0.1.10](https://github.com/KettuAI/relay/releases/tag/v0.1.10)
against their pinned SHA-256 digests. It uses 0.1.10 with the dual-origin configuration
and tests from the earlier release, then applies the workspace changes in a temporary directory.

```sh
mkdir -p out
curl -fsSLo out/relay-source-0.1.8.tar.gz https://tutti.sparkon.cn/workspace/relay-source-0.1.8.tar.gz
curl -fsSLo out/relay-0.1.10.tar.gz https://codeload.github.com/KettuAI/relay/tar.gz/95b796523afe5ce1fbd9c5c73e9744fef05158f9
sh tools/workspace/relay-bridge/build.sh out/relay-source-0.1.8.tar.gz out/relay-0.1.10.tar.gz out/primary-relay
```

1. Publish both source archives from `out/primary-relay/` under `/workspace/`.
2. Retain the previous service binary. Replace only the primary workspace relay
   with `out/primary-relay/tutti-workspace-relay`. Restart the service.
3. Check that `/workspace/relay/v1` reports protocol 1 and version `0.1.10-tutti.1`.
   Verify that the ping endpoint returns HTTP 204 and a previously enrolled computer reconnects.
4. Publish the Web client and signed workspace. Older versions continue to use
   separate outbound accept sockets.

For compatibility or rollback, see the [connection protocol and switches](relay-bridge/PROTOCOL.md).
The previous version accepts new clients. Keep the
[deployed relay source](https://tutti.sparkon.cn/workspace/relay-source.tar.gz) available to users.

### Publish the relay installer

Deploy `relay-pool.mjs` and `relay-node.py` beside `account-service.mjs`. Run `pack.sh` to
publish `relay.sh` and the exact Python installer together. Use HTTPS, disable caching on
both paths, and forward the real client address on the trusted Unix socket. Serve
`/api/workspace/relay-network` without overriding its own CSP or same-origin framing policy.
It returns a script-free document with only activated IP relay paths for authenticated users.
Older clients continue on the primary until updated.

Domain mode uses the unmodified [0.1.8 release](https://github.com/KettuAI/relay/releases/tag/v0.1.8).
Mirror its two `kettu-relay-0.1.8-linux-{amd64,arm64}.tar.gz` archives in `/workspace/`.
Build the IP distribution separately from the standalone relay source. The primary's
[original dual-origin source](https://tutti.sparkon.cn/workspace/relay-source-0.1.8.tar.gz)
includes the pinned Go modules and origin migration changes. With Go 1.27.5, run from the Tutti checkout

```sh
sh tools/workspace/relay-ip/build.sh /path/to/relay-src /path/to/payloads
```

Publish both binaries **and** `tutti-ip-relay-source.tar.gz` from that output at
`/workspace/`. Verify their SHA-256 digests against `IP_HASHES` in `relay-node.py`
before packaging. Keep upstream copyright and license notices with the standalone
AGPL-3.0 relay. Its private keys stay on the node. Never copy an account signing
key to a regional host.

## Recover the account service and primary relay

For the example Linux deployment, install the local health monitor and snapshot timers
with these commands. Adapt the hostname in the health unit for other origins.

```sh
sudo install -d -m700 /var/backups/tutti-accounts
sudo install -m644 tools/workspace/recover.py /usr/local/lib/kettu-workspace/
sudo install -m644 tools/workspace/systemd/tutti-* /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl start tutti-snapshot.service
sudo systemctl enable --now tutti-health.timer tutti-snapshot.timer
```

The health check runs locally six seconds after each check finishes. After three
unsuccessful probes it restarts only the unresponsive active service, at most once
every five minutes per service. A deliberate stop is respected. Check
`journalctl -u tutti-health -u tutti-snapshot` for failures. The snapshot timer uses
SQLite online backup every 15 minutes and keeps 96 private, checksummed snapshots.
Keep the backups private. They contain account data and per-relay signing keys.

A complete primary host outage requires a separate trusted replacement. For off-host
recovery, provision an encrypted backup destination under the operator's control and
transfer verified snapshots with their SHA-256 files over an authenticated channel.
Back up the deployment configuration and signing keys separately. Never put these on
a forwarding relay. Verify the checksum through a trusted channel before restoring.

1. Stop writes and fence the previous primary, including its automatic restarts.
2. On the replacement, stop the account service. Run
   `sudo python3 -I /usr/local/lib/kettu-workspace/recover.py restore /private/workspace-YYYYMMDD-HHMMSS.sqlite /private/restored.sqlite`.
   The command checks the digest, schema and SQLite integrity and requires a new path.
3. Archive any existing database and its WAL and SHM together before installing the
   restored database with the original service ownership and restrictive permissions.
   Restore the original origin, keys, TLS configuration and verified release.
4. Start the services and check the private account socket, primary relay ping, an
   authenticated roster and a test connection before directing traffic to this host.
   Keep the old primary fenced until the new data has been reconciled. Account changes
   since the last transferred snapshot may require manual recovery.

## Update the Web client

For a Web-only update, use the verified `web-workspace` output for the revision on `main`.
Check that the client still works with the deployed services and daemon. Stage the new static
files in a separate release directory. Keep the signed installer, daemon archives, update
feeds and native downloads unchanged. Retain the previous hashed assets for open tabs.
Replace each changed file and its compression variants together. Never overwrite a file in
place if the staging directory shares hard links with the live site.

Switch the web root atomically. Compare the decoded public HTML and referenced scripts with
the verified build, including the sign-in page and a lazy-loaded feature. Check both fresh
and cached responses, then follow the checks below. If a check fails, restore the previous
root and verify the public site again.

## After deployment

1. Check the active release path for each live origin, including any migration origin. Verify the
   site, account and relay services, installer signature, daemon checksum and downloads referenced
   by each active update feed. Keep the last working release if any check fails.
2. Once the rollout succeeds and in-flight downloads finish, keep only the active release per
   origin and the latest verified package per platform and architecture. Recheck the active paths
   before removing superseded release directories. Keep all files from the current build, including
   lazy-loaded assets, signatures, source archives and files referenced by active manifests.
3. Remove the run's staging copies, test fixtures and intermediate builds. Leave published GitHub
   Releases, account data, signing material, tools and dependencies intact.

## Move the workspace to a new HTTPS origin

1. Back up the database using SQLite's backup API. Keep its grant keys, registration key, mail sender, release signing key and relay credentials. Configure DNS, TLS and both Turnstile hostnames before switching the site.
2. Set `TUTTI_WORKSPACE_ORIGIN` on the account service and `KETTU_RELAY_URL` on the relay to the new origin. Set `TUTTI_PREVIOUS_ORIGIN` to the previous HTTPS origin on both services. Use the [dual-origin relay source](https://tutti.sparkon.cn/workspace/relay-source.tar.gz) with its build instructions and license. Both sites must reach the same service instances.
3. In each TLS server block, overwrite the proxied Host header with that site's literal hostname for the accounts and relay routes. Forward the browser Origin unchanged. Verify that a mismatched Origin is rejected. The mail template always uses the canonical site for the logo and verification instructions.
4. Export a common `TUTTI_WORKSPACE_REVISION=$(date +%s)` for both packages. Run `pack.sh` for the new origin without a migration target. For the previous origin only, set `TUTTI_WORKSPACE_MIGRATE_TO` to the exact new HTTPS origin when running `pack.sh`. Sign both installers with the original release key. Publish the destination first. The old installer verifies the signed destination and its revision before the daemon attempts a single trial connection. Only a successful connection to the destination commits the new binding. Keep old hashed assets and archives until the [deployment checks](#after-deployment) pass for both origins. Redirect only browser entry pages after validating login, pairing, and signed downloads. Computers authenticate against the origin they enrolled with, so their relay, token and update endpoints must remain available. A browser needs to sign in once at the new site because its cookies are host-only.
5. Retire the previous origin only after all computers using it have migrated.

## Move an existing daemon's data

1. Sign in to the destination account. Check that the account may read the source machine's
   projects, agent credentials, and session history.
2. As the same Linux user who runs the original daemon, add the computer to the workspace. The
   installer creates `~/.local/share/tutti/data` and `kettu-workspace.service`.
3. Finish active sessions and stop scheduled work before the cutover. Stop both user services
   before copying data. Keep a private backup of both complete data directories. This keeps the
   SQLite databases and their journals at the same point in time.
4. Copy the approved source data into the workspace data directory with `rsync -a`. Exclude
   `/remote/`, `/sync/`, `/versions/`, `/logs/`, `/agent-reports/`, `/published-artifacts.json`,
   `/bot-webhooks.json`, `/external-mcp-token`, `/settings.json`, `/reports/`, `/debug-ports.json`,
   `/debug-next-run`, `/update-resume.json`, and runtime sockets. Skip the runtime state files
   `agent-processes.json`, `running-sessions.json`, `device-leases.json`, `device-access.json`,
   `dispatches.json`, `bots-requests.json`, `bots-handoffs.json`, and `bots-runtime.json` in
   `state/`. Keep the destination binding, credentials, and keys. Review user settings separately.
   Preserve the destination's remote, external MCP, and account configuration.
5. Inspect the copy while stopped. Remove obsolete peer grants from Bots and keep automatic
   triggers disabled until the new peers are approved. Check symlinks, saved project paths,
   scratch sessions and Routines for absolute paths into the original data directory. Relocate
   the copied project or start a fresh session at the new path before resuming work. Start
   `kettu-workspace.service`, verify the copied history and recreate the approved webhooks.
   The two services share access to external projects and harness credentials under the same
   Linux user. Use a separate Linux user for each independent tenant.
6. To roll back, stop `kettu-workspace.service` and start `kettu.service` against its original
   data directory. Changes made to the copy after cutover stay in the workspace directory.

An artifact tied to a source account stays tied to that account in the copy. Review the
`owner_account_id` values in the backup of `state/threads.db`. For artifacts approved for
transfer, export the files under their source account and add them to the destination workspace.

## Sign in and connect a computer

Signing in opens the new session workspace at `/`. With no computer online, a user can write
a draft and open **Add computer**. Tutti never submits a draft automatically. When a computer
comes online the workspace opens it. Subsequent visits prefer the last computer used by this
account in the browser, if available. An explicit computer link only opens that computer.

The sidebar lists sessions from all the account's computers. Open a conversation to work on
its original computer, or choose a computer in the composer before starting a new session.
The browser uses a separate encrypted connection to each computer. Session and project lists
can survive a reload in the same tab, scoped to the current browser key and filtered against
the signed-in account's roster. Reading a transcript requires its computer to be online.

Use **Settings > Computers** to see the full list, open a computer or generate a one-time
command for a new one. The account menu at the bottom of the sidebar also offers **My computers**
to switch computers or revoke access. Select **My account** to change the password or sign out. If a connection
stalls, **Choose another computer** opens `/?manage=1` without starting another connection
attempt while the dialog is open.

The Linux command prints six steps. Interactive terminals also show download progress.
Registration uses the daemon's proxy preferences and the system CA store. When the shell
needs a proxy, the user unit can reuse an HTTP or HTTPS proxy address without credentials.
Configure authenticated proxies in the user's service environment separately. If registration
fails, check the indicated network setting and generate a new command. If registration succeeds
but the computer stays offline, check `~/.local/bin/tutti-workspace relay` and
`journalctl --user -u kettu-workspace.service`. The service keeps retrying.

## Upgrade an enrolled Linux computer

Set `TUTTI_WORKSPACE_INSTALLER` in the account service to the absolute path of the current
signed installer, such as `/srv/tutti/current/workspace/install.sh`. Keep this file read-only
for the service. The computer list compares its revision with the revision reported by each
computer. When an authenticated computer reports an older revision, the account service
automatically asks its local systemd updater to check the signed release. The signal is
an opaque request ID and carries no URL or command. No open browser is required. Requests
expire after 15 minutes. A deferred check is reissued after 30 seconds and a failed one
after five minutes. Only the account owner can manually retry a recently online computer.
The release revision is independent of the upstream runtime version.

On older computers, clicking **Update now** starts the local updater through the existing
encrypted terminal connection. This requires terminal access and an existing session folder
or project. The client opens a separate terminal and schedules the updater outside the
service being restarted. Before timers were available, the client verifies the installer
against the workspace signing key to bootstrap the first update. The installer keeps the
binding, checks for running work and installs the hourly timer. No terminal action runs
in response to the notification alone.

New installations from a signed site set up automatic updates. For recovery on computers
without an authorized terminal or updater, run the following as the enrolled Linux user
while the machine is idle. Replace `https://tutti.example.com` with the HTTPS origin of your workspace.

```sh
installer="$(curl -fsSL https://tutti.example.com/workspace/install.sh)" && sh -c "$installer" sh --upgrade
```

This preserves the enrollment, data and account credentials. It installs the checked package
and restarts the user service if needed. It does not upgrade the installed agents.

The first upgrade moves the managed directory from `~/.local/share/kettu-workspace` to
`~/.local/share/tutti` and leaves a compatibility symlink for existing session paths and
older releases. Keep that link. A fresh install uses only the new directory. If both real
directories already exist, the installer stops without merging them. The user service and
launcher keep their original names so there is only one running instance.

The initial HTTPS installer pins the release public key. A key change needs a trusted manual
upgrade. A systemd user timer checks after two minutes and then hourly, with up to three minutes
of jitter. Only a newer installer signed for the enrolled origin is accepted. The installer
verifies the archive checksum and stages the package beside the running release. During
an automatic update it checks for active turns, approvals, background work and terminal
commands for up to four minutes per attempt. It samples active turns every 2.5 seconds
when no terminal blocks the update. Two reports from the same service, two seconds apart,
must agree. A digest of the process and turn IDs must still match at restart. The updater
rechecks after writing the one-shot recovery plan. An idle computer switches immediately.
The signed updater can also switch when all active turns are at least 30 seconds old
and each has a resumable harness session. Approvals, active
tools, queued messages, terminal and background jobs block the restart. An older host
without recovery support, a migration or a bootstrap must wait for idle.

Only a newer signed automatic update may stop a detached OpenCode service in the
workspace unit. It must be the only blocking process, with no active OpenCode turn and
only resumable sessions of other agents. The updater verifies the installed
executable and local service identity, and asks the CLI for active sessions twice.
A child process, a busy session, an unknown response or a changed identity defers the
update. After a graceful `opencode service stop`, all restart checks run again. A manual
server, a foreground CLI and unrelated processes continue to block the restart.

A confirmed forced update on the same enrolled origin can proceed with a busy
terminal or a nonrecoverable session. The Web confirmation reads the target's
busy report over its existing encrypted link. The installer samples the eligible
subset again inside the install lock and rejects a changed handoff. An incomplete
report never grants automatic continuation. The automatic updater still requires
all active work to pass its checks.

The installer saves only session identifiers, turn start times and release metadata. The
new service matches this one-shot record against the final graceful shutdown snapshot.
After the relay connects, the installer commits the target revision. Once agent
and worktree checks finish, matching sessions enter the existing resume queue
with two concurrent slots by default. Each eligible session gets at most one
continuation prompt. This may consume tokens. The original prompt and shell
commands are never replayed by the installer. An agent may need to inspect previous work.
On failed startup the installer attempts to restore the previous version. Unconfirmed or
interrupted recovery stays manual.

```sh
systemctl --user list-timers kettu-workspace-update.timer
systemctl --user start kettu-workspace-update.service
journalctl --user -u kettu-workspace-update.service -n 20
```

Every check also refreshes the [LiteLLM price catalog](https://github.com/BerriAI/litellm/blob/main/model_prices_and_context_window.json)
over HTTPS, even when the computer is busy. Only the catalog request and its ETag leave the
computer. The updater validates the response, keeps retired models, and atomically replaces
`data/state/prices.json` only when needed. The usage worker picks up new rates within 30 seconds
and reprices estimates in memory, preserving costs reported by agents. If the feed is unavailable
or invalid, the previous snapshot or bundled rates remain in use. Prices are API estimates in USD,
not subscription charges.

Disabling the hourly timer leaves automatic checks from the account service active.
Reinstalling from a signed site enables the timer again.

## Project configuration in conversations

On an updated workspace computer, **Settings > Project config** controls whether new interactive
conversations automatically load project settings, skills, hooks and MCP servers. The default is
on. Hooks and MCP servers can execute commands as the Linux user. Turn this off before opening
untrusted repositories. Existing explicit decisions take priority. Resetting a recorded decision
returns the folder to the computer's default. Automatic decisions are never written as permanent
folder approvals. A delegated task, bot, routine or subagent gets no new access from this option.
Changing this setting does not stop a running process or change a harness's own native permissions.

## Update a harness

In **Settings > Agents** or **Settings > Harnesses**, check the computer at the top of the page.
It initially follows the active conversation. Changing it leaves the conversation in place.
An offline target blocks editing until it reconnects or you select another computer.
Under **Settings > Harnesses**, choose **Update** and review the command for an installed CLI.
**Run** queues it on the selected computer. On Linux the Claude Code installer receives the
selected version explicitly, leaving the configured channel unchanged. The standalone Codex
installer also receives an explicit release. When adopting a supported custom Codex entry
point, Tutti preserves the original at `~/.local/bin/codex.tutti-previous` before installing.
Tutti checks the active executable's version after the command finishes. For **Update manually**,
open the harness to see the selected path. Use the original installation method on that computer
and recheck the version there.

## Verify a new account by email

Ship `avatars.mjs`, `identity.mjs`, `account-service.mjs`, `management.mjs` and `registration.mjs` together.
Existing accounts can still sign in with their password. Password registration requires mail
delivery. Never
expose the registration database, challenge responses, mail queue or service environment in the
web root or logs.

The account service uses the [registration.conf](./registration.conf) systemd drop-in. The two files it
loads are owned by root with mode 0600. Set `TURNSTILE_SITEKEY` and `TURNSTILE_SECRET` in
`turnstile.env`. Restrict the managed widget to the workspace hostname. Only the registration and password recovery frames load
the Cloudflare script. Siteverify must confirm the hostname from `TUTTI_WORKSPACE_ORIGIN` and
the corresponding `signup` or `reset` action for desktop browsers.
Phones can request a single-use mobile ticket without a challenge. The ticket expires
after 30 seconds and is bound to the email, action, site and IP. A mobile user agent is
self-reported. The separate IP and global limits and email verification still apply.

In `registration.env`, set `TUTTI_MAIL_FROM` to a sending address on the verified domain and
`TUTTI_REGISTRATION_KEY` to an independent 32-byte random key encoded as 64 lowercase hexadecimal
characters. Rotating this key invalidates pending codes. The service stores a keyed digest bound
to the normalized mailbox and a random challenge ID. Codes expire after five minutes or five
wrong attempts. Resending replaces the previous code after a one-minute cooldown. Additional
per-address, per-IP and site-wide limits protect the queue. A successful registration consumes
the challenge in the same database transaction as account creation.

The Ubuntu Postfix installation only accepts local sendmail submissions from `kettu-account`.
Keep the SMTP listener disabled. The drop-in grants the account service membership in
`postdrop` and write access to the maildrop directory. Postfix handles delivery to
`[smtp.resend.com]:587` with verified TLS, the username `resend`, and a sending-only credential
scoped to your verified sending domain. Keep the SASL map and its compiled file readable only by root.
After changing the credential, rebuild the map with `postmap hash:/etc/postfix/tutti_sasl`
and reload Postfix. The account process has no access to that credential. Keep the queue
lifetime below five minutes. The SMTP handoff means the upstream accepted the message.
Check delivery events for the final status. Use Resend's test recipient for delivery checks.

## Username and email sign-in

Registration requires an email code and a password. A username is optional. Users who
skipped it or joined earlier can choose one in **My account > Set username** by confirming
their current password. Usernames are permanent and unique across accounts. Use 2 to 24
ASCII letters, digits, Chinese characters, underscores or hyphens, starting with a letter,
Chinese character or digit. ASCII case is ignored for sign-in and uniqueness.

The login form accepts either the username or the full email address. Both use the same
password and attempt limit. The original account ID, enrolled computers and recovery email
stay unchanged. Existing email-only clients continue to work. A username conflict during
signup can be retried with the same unexpired code.

## Password recovery

New accounts enable recovery when the registration code is consumed. Existing users who signed
up before mailbox verification must open **My account > Verify email** while signed in and
enter a code sent to the address already on the account. This proof requires the same browser
session that requested the code. Do not backfill verified addresses from the account list.
A previously unchecked address could belong to someone other than the computer owner.

Use **Forgot password?** at `/login` to request a recovery code. The server responds before
submitting mail and applies the same cooldown to every address, including unknown and
unverified ones. Inspect the account service journal for queue errors. Only verified addresses
receive a reset code. Signup, mailbox verification and reset codes have separate purposes.
Recovery also binds the code to the account ID. A password change cancels pending resets.
Successful recovery consumes the code, replaces the password hash, cancels pending enrollment
commands and revokes all browser sessions in one transaction. It leaves machine credentials
intact and requires a normal login with the new password.

## Verify an installation

Run `node --test --test-concurrency=1 tools/workspace/account-service.test.mjs` for the account
service's HTTP security tests. Verify a fresh browser can open an enrolled machine. On two Linux
accounts in the same workspace, confirm `tutti-workspace hosts` lists the peer and delegate a
small task in both directions. Revoke one machine and confirm the other drops the peer. Re-run a
fresh join command from the owning account to recover the same machine identity.

## Desktop release feeds

Use the Tutti clients workflow in `.github/workflows/desktop.yml`. Download and verify the four
artifact digests for the same revision, then unpack each archive under its artifact name in
`artifacts/`. Each build contains just one architecture. Merge them on the signing host before
publishing either manifest. Supply the desktop private key through `UPDATE_SIGNING_KEY` only for
the signing step.

```sh
node tools/workspace/desktop-manifests.mjs "$version" artifacts release notes.md
node tools/workflow/sign-update-files.mjs --desktop release/latest.yml release/latest-mac.yml
node tools/workspace/desktop-feed.mjs "$version" release feed
```

Upload the release files to GitHub. Publish `feed/download/v<version>` before atomically replacing
`workspace/desktop/latest` with `feed/latest`. Keep previous versions available while clients update,
then follow the [cleanup checks](#after-deployment).

## Administration and marketplace

Deploy all five [account service modules](#verify-a-new-account-by-email) together. After the
service has migrated the database, run `node tools/workspace/bootstrap-admin.mjs`
as its system user with `TUTTI_WORKSPACE_STORE` set and the verified email on stdin.
This only creates the first administrator. Further grants and revocations use
`/admin`. An administrator can review registration, invitations, computers, client
versions, access changes and submissions, without access to the contents of a
computer. Disabling an account retires its sessions and device grants. Enabling
it again does not reissue those grants.

Revoking access leaves the identity reserved. Unbinding retires its keys permanently.
Use a separate Linux user with a fresh data directory to transfer a computer to a
different person. Never give another account a copy of an existing user's agent data.

At `/market`, only administrators can browse listings or submit public GitHub repositories. An
administrator reviews each version before publishing. Signed-in users can also browse the public Kettu directory in their connected workspace.
The account service loads the public directory anonymously from a fixed origin on startup
and every five minutes while idle. Visible catalogs check once a minute and on reconnect.
Concurrent reads share one fetch. A refresh validates all pages before replacing the stored
snapshot. Failed refreshes keep the previous result and retry after 15 seconds, doubling the
delay up to five minutes. The signed-in workspace can display the stored result during a
slow refresh. Kettu official listings, community publishers and Tutti submissions have
separate labels. Refreshing never installs or updates an item. Installation and consent
remain on the chosen computers. Unsupported package formats are for browsing only.

For a client release, prepend the output of `node tools/workspace/downloads.mjs vX.Y.Z`
to the release notes after all referenced artifacts are verified.
