# bb Icon — a macOS menu-bar indicator for bb

Date: 2026-09-29. Status: **approved design, pending spec review.** Amended 2026-11-12
for bb 0.49.0: the pin moves to 0.49.0, and a thread whose machine is offline stays in
Working with a `machine offline` note but no longer spins the Working glyph by itself
(bucket rule 4, the icon rule, and the menu rows). Amended 2026-11-18: rows within a
section follow bb's whole list order, `active` threads first by creation, which this
design had wrongly called moot. Amended 2026-12-02 for bb 0.51.0: the pin moves to 0.51.0,
a child thread sorts by the later of its attention and its last status change as bb's
sidebar now does, and a Failed row whose thread's environment was never created says
`setup failed`. Amended 2026-12-09: an open `/ws` is checked for life — a ping every
30 s and a 45 s silence timeout — after a relay drop left one dead without a close and the
tray `connected` on a stale snapshot; the item leaves the Deferred list. Amended
2026-12-10 for bb 0.52.0: the pin moves to 0.52.0, and bb Icon sends this Mac's bb the
local access token bb keeps in `~/.bb/local-access-token`, as bb's own CLI does, so a bb
set to require sign-in still lets it in (see "Local access token" below).

bb Icon is a macOS menu-bar indicator for [bb](https://getbb.app) threads. It shows
whether any thread needs you, and opens a thread in the bb desktop app on click. It is a
status indicator and launcher — it never runs agents itself.

It is the bb counterpart of Paseo Icon (`gpambrozio/paseo-menubar`, checked out at
`~/repositories/paseo-menubar`). Behaviour is copied from that app's binding design docs
wherever bb allows; this document records only what differs and why. Where this
document is silent, Paseo Icon's `2026-08-16-standalone-menubar-app-design.md` (as
amended by its native-app design) is the reference for behaviour.

## Goal

One glance at the menu bar answers "does any bb thread need me?", and one click takes
you to the thread that does.

## Why not a bb plugin

The first attempt was a bb plugin, and it was dropped on purpose:

- The bb Plugin SDK (0.5.29, bb 0.44.0) has no tray, status-item, or dock-badge API.
  Server, app, and host entries are all JavaScript; none can draw an `NSStatusItem`.
- A plugin would still need a native helper, launched per Mac through a `bb.host`
  entry, compiled on each host or shipped as a binary — and the plugin's app side has
  no public way to learn which host it runs on, so routing a click back to the right
  bb window needed a focus heuristic.
- A standalone app that reads bb's own API is simpler, and is exactly how Paseo Icon
  works against Paseo.

## Say what Paseo Icon says

bb's sidebar has no status buckets of its own, so bb Icon keeps Paseo Icon's five
buckets, labels, order, and glyph rules. Section order, which is also icon priority:

| Bucket | Label | Glyph |
| --- | --- | --- |
| `needsInput` | Needs input | lucide `megaphone` |
| `failed` | Failed | lucide `circle-x` |
| `readyToReview` | Ready to review | lucide `triangle-alert` |
| `working` | Working | lucide `loader-pinwheel` |
| `done` | Done | the bb mark |

The bb mark is `bb-logo.svg` from the bb desktop app's bundled web assets
(`/Applications/bb.app/Contents/Resources/app.asar.unpacked/node_modules/bb-app/app/dist/assets/bb-logo-*.svg`),
vendored into `assets/bb-logo.svg` and rasterized by the same generator Paseo Icon uses.

## Which threads, in which bucket

A thread is **excluded everywhere, counts included**, when `archivedAt != null`,
`deletedAt != null`, or `visibility == "hidden"`.

A thread is **unread** when `(lastReadAt ?? 0) < latestAttentionAt`. This is the
negation of bb's own read test, copied from the bb 0.44.0 web app bundle:
`function x_(e){return(e.lastReadAt??0)>=e.latestAttentionAt}`. bb 0.49.0's bundle has the
same test under another name: `function bh(e){return(e.lastReadAt??0)>=e.latestAttentionAt}`,
and bb 0.52.0's sources have it as `(entry.lastReadAt ?? 0) >= entry.latestAttentionAt` in
`apps/app/src/lib/plugin-sidebar-hooks.ts`.

Each remaining thread lands in exactly one bucket, first match wins:

1. `hasPendingInteraction == true` → **Needs input**
2. `status == "error"` and unread → **Failed**
3. `status == "idle"` and unread → **Ready to review**
4. `status ∈ {starting, active, stopping, pending}`, or any `activity.*Count > 0`
   → **Working**. This includes a thread whose machine is offline (below).
5. otherwise → **Done** (includes idle-and-read and error-and-read)

An unknown `status` value is treated as `idle`, as the bb SDK instructs its own
consumers. This mapping is the one place bb Icon derives state; bb exposes its own
resolved per-thread indicator only to plugin UI, never over its HTTP API. The mapping
is a single pure function with its own test table.

**A thread whose machine is offline.** Since bb 0.45 a disconnected machine no longer
interrupts its threads, so a thread whose machine went offline mid-turn keeps
`status: "active"` until the machine reconnects, and bb reports
`runtime.displayStatus: "waiting-for-host"` for it (`resolveThreadRuntimeStateFromLatestSession`
in bb 0.52.0's `apps/server/src/services/threads/thread-runtime-display.ts`). `runtime` is
decoded leniently: absent, or any other `displayStatus`, changes nothing. Such a thread
stays in **Working** by rule 4 — it will resume when its machine comes back — and its row
says `machine offline`. It is not *running*, though: bb 0.52.0's own rule
(`RUNNING_RUNTIME_STATUSES` and `isThreadWorking` in the Plugin SDK's
`src/internal/thread-status.ts`) counts `waiting-for-host` as not running, and still counts
background activity. So a Working thread **runs now** when its `status` is one of rule 4's
and it is not waiting for its host, or when any `activity.*Count > 0`.

**Icon:** the glyph of the highest-priority non-empty bucket; with no threads, `done`.
Working counts as non-empty here only while at least one of its threads runs now, the
threads past the 15-row cap included; otherwise it is passed over, and the next non-empty
bucket draws (or `done`). A laptop asleep mid-turn therefore does not keep the pinwheel
spinning all night, while its thread stays listed.
**Count:** threads in Needs input + Failed + Ready to review, shown beside the glyph and
hidden when zero. Working and Done are never counted — same reasoning as Paseo Icon.

## Talking to bb

### Discovery

bb.app writes `~/.bb/bb-app-runtime.json` while it runs:

```json
{ "entryPath": "…/bb-app-bridge.mjs", "pid": 16746,
  "serverUrl": "http://127.0.0.1:38886", "startedAt": "…",
  "surface": "desktop", "version": "0.52.0" }
```

bb Icon reads it, watches it with FSEvents (the same watch-and-debounce machinery as
Paseo Icon's registry session), and treats bb as **running** when the file parses, its
`pid` is alive, and an app with bundle id `dev.bb.desktop` is running
(`NSWorkspace` launch/terminate notifications drive re-checks). The server URL comes
only from this file — there is no configuration, no `BB_SERVER_URL`, no pairing.
*Amended by `2026-09-30-bb-menubar-remote-design.md`:* the runtime file, then bb Icon's
own bb Connect pairing — nothing else. This Mac's bb always wins; the paired remote bb is
watched only while no local bb is running. *Amended 2026-12-10:* bb's local access token,
read beside the runtime file, is the one other file read; it says how to get in, never
which server.

### Local access token

*Added 2026-12-10, for bb 0.52.0.* bb 0.52.0 can require sign-in on its API and `/ws`
(bb PR #8146): with the `serverRoutes` experiment and Settings → Devices → Require sign-in
both on (both are off by default), it trusts no request for its loopback address, and
answers 401 `unauthenticated` to a request without a credential. Programs on the server
machine present the local token instead. bb Icon does exactly what bb's own CLI does
(`resolveServerAuthorization` in `apps/cli/src/server-auth.ts`, `readLocalAccessTokenSync`
in `packages/config/src/local-access-token.ts`):

- **The token.** `<data dir>/local-access-token`, mode 0600, which bb's server reads at
  every start and creates with a fresh 32-byte secret when it is missing
  (`readOrCreateSecretFile`); it outlives restarts. The token is `bbl_` plus the file's
  contents, trimmed; an empty file is no token. Only a regular file of at most 4 KiB is
  read (bb's is 44 bytes), and the runtime file only up to 1 MiB, so a FIFO cannot hang
  the read and a huge file is never loaded; either is named without quoting it. A
  symlink is followed, as bb's own reader follows it.
- **Where it goes.** `Authorization: Bearer bbl_…` on every `/api/v1` request and every
  `/ws` upgrade to this Mac's bb, only when the runtime file's `serverUrl` host is
  loopback as bb's `isLoopbackHostname` defines it: `localhost`, 127.0.0.0/8, `::1`, or
  an IPv4-mapped address in 127.0.0.0/8 (`::ffff:127.0.0.1`), which bb's Node
  `BlockList` matches against its IPv4 subnet. Never to any other host, never to a remote
  bb, never through the bb Connect relay.
- **As the CLI reads the URL.** bb's CLI tests the host `new URL` has normalized, and
  WHATWG's IPv4 parser rewrites `127.1`, `0x7f.0.0.1`, `2130706433`, `0177.0.0.1`
  (octal) or a trailing dot as four decimal parts. bb Icon rewrites the runtime file's
  IPv4 host the same way before testing or dialling it, and trusts an IPv4 host only in
  that canonical spelling, so what is tested is what is dialled: `0127.0.0.1` is octal,
  87.0.0.1, and gets nothing.
- **Never through a proxy.** Every request and upgrade to a loopback URL turns the
  system's proxy settings off, PAC included, since the token goes in plain HTTP: macOS
  exempts 127.0.0.1 and `::1` from a proxy by itself, but not the rest of 127.0.0.0/8.
  Every other URL — the relay, getbb.app — keeps the system's proxy settings.
- **No token.** No file — every bb before 0.52.0 — sends nothing, which is how bb Icon has
  always talked to bb. A file that exists but cannot be read, or is not one line of
  visible ASCII, sends nothing and is named in the runtime error row.
- **Harmless when not required.** With sign-in optional, bb lets a request without a
  credential in and ignores a stale or foreign token, so the token is sent whenever there
  is one.
- **Re-reading.** The token is read with the runtime file, after one that exists: at
  start, on a watch event for either file, on the 30 s poll, and on every failure of a
  local session — a 401 on a fetch or on the `/ws` upgrade, a lost socket — debounced as
  any re-read is, so a session's backoff bounds it. A token that differs from the one in
  use is a new server: the session is replaced, as for a new port.
- **A password.** It gives full owner access to this Mac's bb. It lives only in memory;
  every rendering of it is redacted, header values are never printed, and the
  `.fetch` and `.open` rows are scrubbed of it.
- **A 401 anyway** — the token is missing, unreadable, or refused — still reads "bb now
  requires authentication" in the `.fetch` row, or `bb live updates: the server refused
  the connection (HTTP 401)` for the socket.

Only one bb server is watched at a time. A bb.app on this Mac pointed at a remote server
is not followed; bb Icon pairs with that server as its own device instead (see the remote
design).

### Snapshot

- `GET {serverUrl}/api/v1/threads?archived=false&limit=200&offset=N` → array of
  thread rows (the same shape `bb thread list --json` prints, including
  `hasPendingInteraction`, `lastReadAt`, `latestAttentionAt`, `queuedWork`, `runtime`,
  `activity`). Without `archived=false` the route returns archived threads too; hidden
  threads are excluded unless `includeHidden=true` is passed. bb's route pages, and its
  default page size is not documented, so bb Icon pages explicitly: 200 per request,
  `offset` advancing until a short page, at most 25 pages. Reaching that ceiling adds a
  `Not all threads shown` note — the menu never presents a subset as the whole.
- `GET {serverUrl}/api/v1/projects` → array with `id` and `name`, for row labels.

Both answer on loopback without credentials in bb 0.52.0 unless it requires sign-in;
then they need the local access token (see "Local access token"). Decoding is lenient: unknown
fields are ignored, unknown enum values map to a documented default, and one thread
that fails to decode is dropped and named in the error row — it never costs the rest.

### Live updates

bb's web client subscribes over a WebSocket at `{serverUrl}/ws` (the path replaces the
URL's path; `http→ws`, `https→wss`). bb Icon does the same:

- On open, send `{"type":"subscribe","target":{"kind":"thread-list"}}` and
  `{"type":"subscribe","target":{"kind":"project-list"}}`.
- Every `{"type":"changed","entity":"thread"|"project",…}` message schedules a
  re-fetch of the snapshot, debounced ~250 ms so a burst of `events-appended`
  messages costs one fetch. Other message types (`plugin-signal`, …) are ignored.
- Re-fetches start at most once per second. A running thread sends
  `events-appended` for as long as it runs, so the debounce alone would fetch
  back to back; a re-fetch owed sooner than a second after the previous one
  started waits out the rest of that second. Only one fetch runs at a time, and
  invalidations that arrive while one runs or waits cost exactly one more.
- On every (re)connect, re-fetch unconditionally and at once, whatever the
  once-per-second cap — invalidations sent while disconnected are lost.
- While open, send `{"type":"ping"}` every 30 s; bb 0.52.0 answers `{"type":"pong"}`
  (`case "ping"` in its realtime message handler). Any frame at all — a pong, an
  invalidation, one bb Icon ignores — proves the socket alive. When none has arrived for
  45 s, the socket is lost: it is closed, so none of its late callbacks land, the status
  goes to `reconnecting` (rows dropped, glyph dimmed; a remote bb's relay is probed as for
  any lost socket), and the reconnect below follows, with its fetch on open. A socket can
  die without a close or an error ever reaching the app: on 2026-12-09 a getbb.app relay
  drop left bb Icon's `/ws` `CLOSED` in the kernel with `URLSession`'s receive still
  pending, and the tray showed a finished thread as Working for hours. The ping is an
  application message, not a WebSocket control frame, so its answer comes from bb itself,
  through the relay and its tunnel, rather than from whichever proxy holds the TCP
  connection. 45 s is longer than one ping interval, so a ping's answer always lands
  before the deadline it pushes back. Both timers run only while open.
- Reconnect with bb's own `BbRealtimeClient` backoff: 1 s initial delay, ×1.5 per
  attempt, capped at 30 s, reset on a successful open. An open counts as successful
  once its first fetch succeeds: a bb that accepts the socket and then fails every
  fetch (authentication, a shape this build cannot read) is retried at a growing
  interval, not every second.
  Backoff, debounce, the fetch cap, the ping, and the silence timeout run on an
  injected clock so they are tested without sleeps.
- A socket that fails before it opens names the reason in the error row
  (`bb live updates: …`), so a moved or refused `/ws` is not a silent
  `reconnecting`; the next successful fetch clears it. A socket lost after it opened
  is a bb restart and reads only as `reconnecting`.

This protocol is an **unsupported surface**: `/api/v1` and `/ws` are bb internals, not
the Plugin SDK. The app is pinned to what bb 0.52.0 does, in the same way Paseo Icon is
pinned to the Paseo wire and registry. When bb changes them, the failure must name
itself: HTTP 401/403 → "bb now requires authentication", a decode failure names the
field, a WebSocket close is a reconnecting state, not silence.

## Menu

The window-style `MenuBarExtra` panel from Paseo Icon, unchanged in structure:

```
Needs input
  Fix login redirect  ·  web-app
Failed
  Migrate schema  ·  api
Ready to review
  Add rate limiting  ·  bb-plugins
Working
  Refactor terminal input  ·  web-app
Done
  Bump deps  ·  web-app
─────────────────────────
bb · connected
─────────────────────────
Open bb
Start at login  ✓
Quit bb Icon            ⌘Q
```

- Rows show the thread's `title`, else `titleFallback`, else its id, then the
  project name, then `machine offline` when the thread is waiting for its host
  (`Refactor terminal input  ·  web-app  ·  machine offline`), then `setup failed` on a
  **Failed** row whose `runtime.failure` is `"provisioning"`
  (`Add rate limiting  ·  bb-plugins  ·  setup failed`). Nothing else. Since bb 0.51
  (`threadFailureKindValues` in `packages/domain/src/thread-failure-kind.ts`) that value
  marks a thread whose environment was never created, so its agent never ran; bb shows it
  only in the thread's Info tab. `runtime.failure` is decoded leniently: absent, null, or
  any other value changes nothing. A read thread with that failure is in Done, where it
  carries no note: the user has already seen it.
- Rows within a section use bb's own list order, copied from `compareStandardThreads`
  and `latestSortActivityAt` in bb 0.52.0's
  `plugins/thread-list/app/model/project-thread-groups.ts`: `active` threads first, by
  `createdAt` descending; then every other thread by its sort time descending, then
  `createdAt` descending; `id` ascending breaks any remaining tie. The `active` step
  matters: Working mixes `active` threads with `starting`, `stopping`, `pending`, and
  idle threads with background work, and an older thread that starts a new turn keeps
  its place by creation, as in bb's sidebar. A root's sort time is `latestAttentionAt`; a
  child's (`parentThreadId` set) is `max(latestAttentionAt, statusChangedAt)`, because a
  child that finishes cleanly leaves `latestAttentionAt` alone and would otherwise sink
  below older siblings (bb #8027). bb sorts children only among their siblings, under
  their parent, and never against a root; bb Icon's sections are flat and mix the two, so
  each row keeps the key bb gives its own level. One key per row keeps the order strict.
  A child without `statusChangedAt` (a bb before 0.51) sorts by `latestAttentionAt`. The
  API's own response order is not relied on.
- Empty sections are omitted. Each section caps at 15 rows with a visible
  `…and N more` row that opens bb. No silent caps; every row keyed by thread id.
- The status line reads `connected`, `connecting`, `reconnecting`, or
  `bb is not running`, plus a named error row when there is one.

### When bb is not running

The icon stays. It shows the `done` glyph dimmed, no count, and the panel holds only
the `bb is not running` line, **Open bb**, Start at login, and Quit. The rows from the
last connection are dropped, not kept — the icon never shows data it cannot vouch for.
The glyph is dimmed the same way while connecting or reconnecting, because the rows are
gone then too: dimmed means "not connected", whatever the reason.

## Click-through

bb.app registers no URL scheme, so there is no deep link. bb itself can navigate its
connected apps: `bb thread open <id>` is a thin wrapper over
`POST {serverUrl}/api/v1/threads/<id>/open` with body `{"file":null}`, which answers
`{"delivered": N}` — the number of connected clients the request reached. bb
Icon calls that endpoint directly rather than spawning the CLI, so there is no Node
subprocess, no CLI path inside the bundle to track, and no inherited `BB_THREAD_ID`
(the CLI refuses to open a different thread when that is set).

A row click:

1. Activates bb.app (`dev.bb.desktop`) through `NSWorkspace`.
2. POSTs the open request.

A failed request, a non-2xx status, or `delivered == 0` is named in the error row
("bb had no open window to show the thread in"). The request reaches every connected
bb client, not only this Mac's window — the same behaviour as `bb thread open`.
bb 0.52.0 counts every connected `/ws` socket in `delivered`, bb Icon's own realtime
socket included, so the count overstates the windows that navigated. `delivered == 0`
still means no window saw the click, but it only happens when nothing at all is
connected.

`…and N more` and **Open bb** only activate bb.app (launching it when not running).

## Where logic goes

Paseo Icon's rule holds: **if it does not touch AppKit or SwiftUI, it does not belong
in the app target.**

| Path under `BBIconPackage/Sources/` | Owns |
| --- | --- |
| `BBIconCore/ErrorText.swift` | Ported unchanged. |
| `BBIconCore/ClockTimer.swift` | The one timer the debounce, reconnect, and poll share, on an injected clock. |
| `BBIconCore/Runtime/RuntimeFile.swift` | Parse `bb-app-runtime.json`. No I/O. |
| `BBIconCore/Runtime/RuntimeSession.swift` | Watch, debounce, liveness, the "not running" state. |
| `BBIconCore/Runtime/DirectoryWatcher.swift` | Keeping the `~/.bb` watch attached. Ported from Paseo Icon's `RegistryWatcher`. |
| `BBIconCore/Runtime/FSEventsWatch.swift` | Ported from Paseo Icon, with the path filter injected. |
| `BBIconCore/Server/APIModels.swift` | Lenient `Decodable` thread and project rows. |
| `BBIconCore/Server/HTTPClient.swift` | One HTTP round trip, injected; the `URLSession` one ships. |
| `BBIconCore/Server/BBAPI.swift` | The two GETs, the open-thread request, and their failure text. |
| `BBIconCore/Server/WebSocketTransport.swift`, `URLSessionWebSocketTransport.swift` | The socket, injected. Ported from Paseo Icon. |
| `BBIconCore/Server/RealtimeSession.swift` | `/ws`: subscribe, invalidate, debounce, cap re-fetches, ping, silence timeout, reconnect. |
| `BBIconCore/Store/ThreadStore.swift` | The latest snapshot and connection state. |
| `BBIconCore/Store/ServerConnection.swift` | Server changes: stop the old session, start the new one, drop stale answers. |
| `BBIconCore/Tray/Bucket.swift` | The bucket mapping above. Pure. |
| `BBIconCore/Tray/TrayViewModel.swift` | Ported: store → icon, count, sections. |
| `BBIconCore/Tray/MenuModel.swift` | Ported: the menu as data. |
| `BBIcon/TrayIcons.swift`, `MenuBarLabel.swift`, `MenuContent.swift` | Ported with renames. |
| `BBIcon/AppCoordinator.swift`, `BBIconApp.swift` | Object graph, login item, `NSWorkspace`. |

Swift 6 strict concurrency, `@MainActor` where the code says so, collaborators
injected, and Paseo Icon's "never crash the tray" rules (no force unwraps, no `try!`,
no unchecked arithmetic on untrusted numbers) all carry over.

Nothing from Paseo Icon's `Registry/` (LevelDB, snappy, SSTable, WAL), `Daemon/`
(Paseo wire, E2EE, relay), or the `swift-sodium` dependency is needed. `swift-clocks`
stays for deterministic timer tests.

## Testing

- **Swift Testing** on `BBIconCore`, with fakes for the file system, HTTP, WebSocket
  transport, process liveness, and clock. The bucket mapping gets a table test covering
  every row of the rule list, including unknown status, background activity, and a
  thread waiting for its host.
- **Fixtures** recorded from a real bb 0.44.0: a `/api/v1/threads` and
  `/api/v1/projects` response and a stream of `/ws` messages, anonymised. The thread page
  was brought to bb 0.49.0's shape against a live 0.49.0, and the one `/ws` frame that
  carries thread fields against 0.49.0's sources (`parentNotifications` added;
  `activity.activeGoalCount` and `runtime.hostReconnectGraceExpiresAt` removed); the
  project list is unchanged. The thread page then gained 0.51.0's `statusChangedAt` and
  `runtime.failure`, checked against a live, throwaway 0.51.0, and 0.52.0's
  `workEnvironmentIds`, which bb Icon ignores.
- **vitest** for `scripts/` (icon generator, bundler), as in Paseo Icon.
- An opt-in live test against the developer's running bb (loopback), skipped by
  default. It runs the production chain — runtime file and token through
  `RuntimeSession`, `ServerConnection` over real HTTP and `/ws` — and, against a
  throwaway bb with sign-in required, checks both that the token gets in and that bb
  refuses bb Icon without it.
- The menu bar itself — glyph rendering at Retina scale, click-through, the login item
  — is verifiable only by a human running the app. Reports say so rather than
  narrating a check that was not performed.

## Repository

`~/repositories/bb-menubar` (to be pushed as `gpambrozio/bb-menubar`), licensed like
Paseo Icon (AGPL-3.0-or-later). Layout mirrors Paseo Icon: `BBIconPackage/` (Swift
package, `swift-tools-version: 6.1`, `platforms: [.macOS(.v14)]`), `scripts/` (plain
`.mjs`, tested), `assets/`, `docs/superpowers/`, `AGENTS.md`, `README.md`,
`CHANGELOG.md`. The tray glyphs are generated by `npm run icons` and not committed,
with the load-bearing `.gitkeep` Paseo Icon documents.

Names: display name **bb Icon**, bundle `BBIcon.app`, bundle id
`br.eng.gustavo.bb-menubar`, `LSUIElement` true, single instance.

## Deferred

Watching a **remote** bb server (bb Connect) was deferred here; it has moved to
`2026-09-30-bb-menubar-remote-design.md`, which pairs bb Icon with one remote server
through a machine code. What that design still defers is listed there.

- The dmg and the Homebrew cask (copy Paseo Icon's pipeline). Signing and notarization
  are done: `npm run dist -- --identity "Developer ID Application: …"`.
- Several bb servers at once.
- Resolving `@project:`/`@thread:` mention tokens in titles the way bb's sidebar does.
- Keyboard navigation in the panel (a known gap inherited from Paseo Icon).
