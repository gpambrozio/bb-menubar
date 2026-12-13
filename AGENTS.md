# AGENTS.md

bb Icon is a macOS menu-bar indicator for [bb](https://getbb.app) threads. It shows
whether any thread on this Mac's bb — or, when this Mac runs none, on the one remote bb it
is paired with over bb Connect — needs you, and opens a thread in the bb desktop app on
click. It is a status indicator and launcher — it never runs agents itself.

It is the bb counterpart of Paseo Icon (`gpambrozio/paseo-menubar`, checked out at
`~/repositories/paseo-menubar`), and its tray UI is ported from there with renames. Where
this repo's design is silent on behaviour, Paseo Icon's is the reference.

**The app is a Swift package.** `BBIconPackage/` holds everything that ships: `BBIconCore`
is the whole program and is tested without a menu bar, `BBIcon` is the `MenuBarExtra` shell
around it. What is left at the repository root is build tooling under `scripts/`, plain
`.mjs` that nothing compiles.

**bb Connect is BBConnectKit's.** Pairing (`Pairing`, `ConnectPairing`), the relay's desktop
session (`ConnectSession`), the relay probe (`ConnectHealth`), the Keychain store of one
pairing per handle (`KeychainPairingStore`), `HTTPClient` with its redirect-refusing
`URLSessionHTTPClient`, and `MessageError`/`errorText` come from
[BBConnectKit](https://github.com/gpambrozio/BBConnectKit), a remote Swift package shared with bb
shell, pinned to an exact release (`exact: "0.2.0"`) in `BBIconPackage/Package.swift`. A fix to any of
those goes to the kit (with its tests), a kit release is tagged, then the pin moves; bb Icon keeps no copy. The kit is **private** for now, so resolving
the package (`swift build`, `swift test`, `npm run dist`) needs git credentials for github.com
that can read it (`gh auth setup-git` does it). bb Icon keeps what is its own: one pairing per
Mac on top of the kit's store (`OnePairingStore`), the design's wording where the kit names no
app (`ConnectWording`), and the loopback proxy bypass (`DirectLoopbackHTTPClient`).

## The spec is the authority

| Document | Standing |
| --- | --- |
| `docs/superpowers/specs/2026-09-29-bb-menubar-design.md` | **Binding** for behaviour: which threads, which bucket, what the menu says, how bb is reached. It has been amended during implementation; the amendments bind too. |
| `docs/superpowers/specs/2026-09-30-bb-menubar-remote-design.md` | **Binding** amendment: watching a remote bb over bb Connect — pairing, the credential, which server wins, naming relay failures, Forget. Where it is silent, the original design binds. |
| `docs/superpowers/plans/2026-09-29-bb-menubar.md`, `2026-09-30-bb-menubar-remote.md` | Historical. Written before the code; review changed both afterwards, and the committed code wins. |

Read both designs before non-trivial work. Do **not** implement from the plan.

## Where logic goes

The rule that shapes this codebase: **if it does not touch AppKit or SwiftUI, it does not
belong in the app target.** Everything else is pure or takes its collaborators by
injection, and is tested without a menu bar — which is the only way a menu bar app that no
agent can see gets tested at all.

| Path under `BBIconPackage/Sources/` | Owns |
| --- | --- |
| `BBIconCore/Scrubbing.swift` | `scrubbing(_:from:)`: a secret (a credential, the local token) replaced by `Pairing.redacted` in failure text. `MessageError` and `errorText` are BBConnectKit's. |
| `BBIconCore/ClockTimer.swift` | The clock-driven timer both sessions use for debounce, backoff, and polling. |
| `BBIconCore/ResourceBundleLocator.swift` | Finding the app target's resource bundle (the tray icons) without `Bundle.module`, in a fixed order, nil when absent. |
| `BBIconCore/Runtime/RuntimeFile.swift` | Parse `~/.bb/bb-app-runtime.json`, rewriting an IPv4 host as WHATWG's `new URL` does, and `contentsIfPresent`, the one read (nil when missing; a regular file up to a size limit, else named) both of bb's files go through. |
| `BBIconCore/Runtime/LocalAccessToken.swift` | bb's local access token (`~/.bb/local-access-token`): parsing it as bb does, the loopback test it is sent under, and redacting it from every rendering. |
| `BBIconCore/Runtime/RuntimeSession.swift` | Watch, debounce, poll, liveness, the "not running" state, and reading the local access token beside a runtime file. |
| `BBIconCore/Runtime/DirectoryWatcher.swift` | Keeping the directory watch attached. |
| `BBIconCore/Runtime/FSEventsWatch.swift` | The production watch: FSEvents with file-level events. Ported. |
| `BBIconCore/Server/APIModels.swift` | Lenient thread and project rows. |
| `BBIconCore/Server/HTTPClient.swift` | `DirectLoopbackHTTPClient`, the production client: two of BBConnectKit's `URLSessionHTTPClient` (which never follows a redirect), one with every proxy off for a loopback URL (`LoopbackDial`). The `HTTPClient` protocol it is injected as is the kit's. |
| `BBIconCore/Server/BBAPI.swift` | The paged snapshot fetch, the open-thread POST, and `BBAPIError`. |
| `BBIconCore/Server/WebSocketTransport.swift`, `URLSessionWebSocketTransport.swift` | One WebSocket connection, injected. Ported. Its delegate refuses redirects on the upgrade, it keeps no cookies (so a `Cookie` header goes out as set), a refused upgrade is named by its HTTP status, and a loopback upgrade goes through no proxy. |
| `BBIconCore/Server/RealtimeSession.swift` | `/ws`: an optional per-dial preparation (a remote bb's session cookie), subscribe, invalidate, debounce, re-fetch (at most once a second), a ping every 30 s and a 45 s silence timeout that drops a socket gone quiet, reconnect, and scrubbing every dial header value out of failure text. |
| `BBIconCore/Connect/OnePairingStore.swift` | `SinglePairingStore`, the one pairing per Mac, and `OnePairingStore`, which keeps it on top of the kit's `KeychainPairingStore` (service `br.eng.gustavo.bb-menubar.connect`, account the handle): a save removes every other item first, listing them by account alone so no secret is read (`PairingStore.handles()`); 0.2.5's fixed-account item is moved before each load, and its pairing wins over every other item (0.2.5 saved it after any later version's, across a downgrade); a pairing beside any other item without it, readable or not (a damaged 0.2.5 item among them), is named (`.several`), never chosen between, and both are kept; an unreadable item alone is named. A load that removed pairings says which (`loadNamingDisplaced`), including a pairing the move saved over under the same handle when its machine id differs (another device, still listed at getbb.app), and, as maybe displaced, one it saved over that was there but could not be read (its device unknown: "may still list"); a known same machine id is silent; before a move it reads 0.2.5's item and that one destination alone (`readItem`), and no other item, so one this build may not read cannot block the move, and an ordinary launch reads the store once. |
| `BBIconCore/Connect/ConnectWording.swift` | The design's words for the kit's failures that name bb Icon (an unreadable redeem answer, a revoked pairing, a failed desktop session, an unreadable probe answer); every other message is the kit's. |
| `BBIconCore/Connect/PairingController.swift` | The pairing's life: the launch-time load, pair, Forget — their order, the `.pairing` row, the races between them (a stale load, a Forget during a save), the getbb.app/dashboard pointer for any pairing that is dropped (one a load removed included, through `takeLoadNotice()`, once), and whether one is under way. Keychain calls go through an injected executor, off the main thread. |
| `BBIconCore/Store/ThreadStore.swift` | The latest snapshot, connection state, the remote server's name and the paired handle, and the error rows (`ErrorSource`; `.pairing` is a Keychain failure, owned by `PairingController`). |
| `BBIconCore/Store/ServerConnection.swift` | Which server — this Mac's bb, else the pairing — its realtime session and API, the order of a server change, the relay probe for a failing remote, which open-thread answer may land, the local access token on a loopback bb's requests and nowhere else, asking for bb's files to be read again when a local bb fails, and scrubbing a remote credential or the local token out of every `.fetch` and `.open` row. |
| `BBIconCore/Tray/Bucket.swift` | The bucket rule, the unread test, the running test, and bb's list order. Pure. |
| `BBIconCore/Tray/TrayViewModel.swift` | Store state to icon, count, sections. |
| `BBIconCore/Tray/MenuModel.swift` | The menu as data. Every row, label, and rule. |
| `BBIcon/TrayIcons.swift` | The five bucket glyphs as template images, from the bundle `ResourceBundleLocator` finds. |
| `BBIcon/MenuBarLabel.swift` | The rendered menu bar item: glyph plus count, dimmed when not connected. |
| `BBIcon/MenuContent.swift` | Renders `[MenuItem]` as the panel's rows. Decides nothing. |
| `BBIcon/PairingWindow.swift` | The "Connect to a remote bb…" window: instructions, code field, the named failure. Decides nothing. |
| `BBIcon/AppCoordinator.swift` | Wiring: the object graph, login item, alerts (the Forget confirmation among them), the pairing window, `NSWorkspace`. |
| `BBIcon/Foreground.swift` | Putting the pairing window and every alert in front of other apps' windows, which an accessory app must do by hand. |
| `BBIcon/BBIconApp.swift` | The `MenuBarExtra` scene and the app delegate, which holds a quit until a pair or Forget under way has finished and any failure or notice it produced has been shown. |

If you find yourself adding a decision to `AppCoordinator`, that is the signal to extract it
into `BBIconCore` instead.

## Critical rules

- **`/api/v1` and `/ws` are unsupported surfaces, pinned to bb 0.52.0.** They are bb
  internals, not the Plugin SDK, and bb may change them in any release. Decoding is lenient
  (unknown fields ignored, unknown status reads as idle, one bad row is dropped and named),
  and every other break must name itself in the menu: HTTP 401/403 says bb now requires
  authentication (from this Mac's bb, which gets bb Icon's local access token, that means
  the token was missing or refused), a decode failure names the path and field, a socket
  that fails before it opens says `bb live updates: …` (a refused upgrade names its HTTP status), and an open
  socket that stays silent for 45 s, through a `{"type":"ping"}` every 30 s that bb answers
  `{"type":"pong"}`, is dropped and reconnected rather than trusted. For a remote
  bb, a failing fetch or socket is followed by a probe of the relay's `/api/connect/servers`
  (also unsupported, from bb's `connect-client`), whose finding — revoked, offline,
  unreachable — replaces the `.fetch` row's text. The relay's `/api/connect/desktop-session`,
  which mints the cookie a remote `/ws` upgrade needs, is unsupported too and was found by a
  live test, not in bb's sources; a refusal or an answer that is not the expected cookie is
  named, never guessed around. When bb Icon goes quiet after a bb update, that is a bug here, not an
  acceptable failure mode.
- **The unread rule, the list order, and the running test are copied from bb, not invented.** Unread
  is `(lastReadAt ?? 0) < latestAttentionAt`, the negation of bb 0.52.0's own read test
  (`(e.lastReadAt??0)>=e.latestAttentionAt`). Rows within a section sort as bb's
  `compareStandardThreads` does: `active` threads first, by `createdAt` descending; every
  other thread by its sort time descending, then `createdAt` descending; `id` ascending
  last. A root's sort time is `latestAttentionAt`; a child's (`parentThreadId` set) is
  `max(latestAttentionAt, statusChangedAt)`, bb 0.52.0's `latestSortActivityAt`. bb never
  compares a child with a root, but bb Icon's sections mix them, so each row keeps its own
  level's key. Working mixes `active` with other statuses, so the first step matters.
  A Working thread whose `runtime.displayStatus` is `waiting-for-host` (its machine is
  offline) is not running, as bb 0.52.0's `RUNNING_RUNTIME_STATUSES` says: it
  keeps its Working row, marked `machine offline`, but draws the Working glyph only through
  background activity. All three live in `Tray/Bucket.swift`. If bb changes any of them,
  copy the new one from its bundle or sources and cite it; do not improve on it.
- **The runtime file, then the pairing — nothing else.** `~/.bb/bb-app-runtime.json`,
  written by bb.app (`dev.bb.desktop`) while it runs, names this Mac's bb, and it always
  wins. `~/.bb/local-access-token` is read with it, after a runtime file that exists, and
  only says how to get in, never which server. Only while no local bb is running does bb
  Icon watch the one remote bb it is paired with, whose address is the stored pairing's `https://<handle>.getbb.app`. There is no
  configuration, no environment variable, and no port scan, and bb.app's own
  `server-target.json` is not read. A file whose `pid` is dead reads as not running — bb
  crashed without cleaning up — and is never dialled.
- **The bb Connect credential is a password, and so is the session cookie minted with it.**
  The credential reaches a server whose API runs commands. It lives only in memory and in
  the one Keychain item (service `br.eng.gustavo.bb-menubar.connect`, account the handle) — never in a file,
  `UserDefaults`, a log line, error text, a test failure, or a commit. `Pairing`'s
  `description`, `debugDescription`, and `Mirror` redact it, and any failure text built
  around a request that carried it is scrubbed (`scrubbing(_:from:)`). The relay's
  `__Secure-bb-connect.desktop_session` cookie is minted per `/ws` dial, sent only on that
  upgrade, and kept nowhere: no `URLSession` bb Icon uses has a cookie store,
  `TransportRequest` renders header names without values, `ConnectSession`'s errors never
  quote the answer, and `RealtimeSession` scrubs every dial header value (a cookie's value
  on its own too) out of failure text. Redirects are refused on every HTTP request and on the
  `/ws` upgrade, because `URLSession` would carry the `x-bb-connect-machine` header to
  whatever host `Location` names. A `Pairing` can only point at `https://<handle>.getbb.app`
  with one DNS label, checked at construction and again when the Keychain item is decoded;
  a pasted payload whose `apex` is not `https://getbb.app` is refused before the code is
  sent anywhere. Tests use obviously fake values like `cred-test`.
- **bb's local access token is a password too, and goes only to a loopback bb.** Since bb
  0.52.0, bb can require sign-in on `/api` and `/ws` (the `serverRoutes` experiment plus
  Settings → Devices → Require sign-in, both off by default), and then trusts no request
  for its loopback address. bb Icon does what bb's own CLI does
  (`resolveServerAuthorization` in `apps/cli/src/server-auth.ts`): it reads
  `~/.bb/local-access-token` (bb creates it, mode 0600, at a start that finds none, and
  keeps it across restarts) and sends `Authorization: Bearer bbl_<contents, trimmed>` on
  every request and `/ws` upgrade, only when the runtime file's `serverUrl` host is
  `localhost`, 127.0.0.0/8, `::1`, or IPv4-mapped 127.0.0.0/8 (bb's `isLoopbackHostname`
  over a Node `BlockList`, copied, not improved), and never to a remote bb or the relay.
  The runtime file's IPv4 host is first rewritten as WHATWG's `new URL` reads it, as the
  CLI's is, and only that canonical spelling is trusted, so the host tested is the host
  dialled. Every loopback request and upgrade goes through no proxy (`LoopbackDial`):
  the token travels in plain HTTP, and macOS exempts only 127.0.0.1 and `::1` from a
  proxy by itself. The token file is read only if it is a regular file of at most 4 KiB. No file (any bb before 0.52.0) sends nothing; a
  file that cannot be used is named in the `.runtime` row and sends nothing. With sign-in
  not required, bb ignores a stale or foreign token, so sending it is always safe. It is
  re-read with the runtime file — on a watch event for either file, the poll, and every
  failure of a local session (a 401 among them), debounced by `RuntimeSession` — and a new
  token is a new target. It lives only in memory: `LocalAccessToken`'s renderings redact
  it, `TransportRequest` and `BBAPI` print header names only, and `.fetch`/`.open` rows
  are scrubbed of its secret. Tests use fakes like `secret-test`.
- **Buckets, labels, and order are Paseo Icon's.** bb has no status buckets, so the five
  sections, their labels, their order (which is also icon priority), and their glyphs are
  exactly the spec's "Say what Paseo Icon says" table. The bucket mapping is the one place
  this app derives state; keep it a single pure function with its table test.
- **`delivered` counts every `/ws` client, bb Icon's own included.** The open endpoint
  answers `{"delivered": N}`, and bb 0.52.0 counts every connected `/ws` socket — the tray's
  realtime socket among them. So `delivered` overstates the windows that navigated;
  `delivered == 0` still means no window saw the click, but only when nothing at all is
  connected. Do not read a positive count as proof a bb window opened the thread.
- **Never crash the tray.** No force unwraps, no `try!`, no `fatalError`, no unchecked
  index arithmetic, and no arithmetic on server-supplied numbers before they are bounded. A
  Swift trap is uncatchable and takes the menu bar item with it, leaving nothing to click
  and nothing to quit.
- **No silent caps.** Any truncated list renders a visible row — `…and N more` per section,
  `Not all threads shown` when paging hits its ceiling — and every `MenuItem` carries a
  unique `id`. SwiftUI's `ForEach` keys on it, so two rows that collide become one, which is
  a silent cap by another route.
- **Every failure the user can hit is named in an error row**, never swallowed.
- **Nothing is shown that cannot be vouched for.** When bb is not running, connecting, or
  reconnecting, the rows from the last connection are dropped and the glyph is dimmed.
- **`@MainActor` where the code says so, and callbacks that cross a thread must hop.**
  FSEvents re-enters through `MainActor.assumeIsolated`; the `NSWorkspace` open completion,
  which arrives on an arbitrary queue, resumes a checked continuation that the main-actor
  caller awaits, and only `Sendable` failure text crosses it. An annotation that silences
  the compiler without making the guarantee is a bug.
- **Collaborators are injected, never reached for** — the file read, process liveness, the
  watch, HTTP, the WebSocket transport, and the clock. That is what makes the chain
  testable without bb, a menu bar, or real sleeps.

## Working here

```bash
SHARP_IGNORE_GLOBAL_LIBVIPS=1 npm install   # Homebrew libvips breaks sharp's prebuild
npm test                                    # vitest (scripts) then swift test
swift test --package-path BBIconPackage
npx vitest run                              # build tooling only
npm run typecheck
npm run icons                               # tray glyphs and the app icon
BB_ICON_LIVE=1 swift test --package-path BBIconPackage --filter LiveBBTests
BB_ICON_LIVE=1 BB_ICON_LIVE_RUNTIME_FILE=<dir>/bb-app-runtime.json swift test …  # another bb's
BB_ICON_LIVE_SIGN_IN_REQUIRED=1 BB_ICON_LIVE=1 BB_ICON_LIVE_RUNTIME_FILE=… swift test …  # one requiring sign-in
BB_ICON_LIVE_REMOTE=1 swift test --package-path BBIconPackage --filter LiveRemoteTests
npm run dist                                # unsigned release/native/BBIcon.app
```

On this development machine `~/.npm` is root-owned, so `npm install` needs
`--cache "$TMPDIR/npm-cache"`.

- **Inside the bb sandbox, `swift build` and `swift test` cannot run.** Use the
  `xcode_build` MCP tool with scheme `BBIconPackage-Package` instead, and then check the
  result yourself with `xcrun xcresulttool` against the `.xcresult` it produced (for
  example `xcrun xcresulttool get test-results summary --path <bundle>.xcresult`). The
  tool's own pass/fail verdict has misreported before; the result bundle is the evidence.
  For the same reason `npm test` only gets through its vitest half there, and
  `npm run dist` cannot run at all. The live tests' variables reach the test process
  through `xcodebuild`'s `TEST_RUNNER_` prefix (`TEST_RUNNER_BB_ICON_LIVE=1`); the tool
  passes no environment, so run those with `xcodebuild … test
  -only-testing:BBIconCoreTests/LiveBBTests -resultBundlePath <bundle>` from the shell,
  which works there, and check the bundle the same way.
- **Re-pinning to a newer bb than this Mac runs:** start a throwaway one from npm
  (`bb-app@X.Y.Z`, its native add-ons allowed through `allowScripts`) under `env -i` with
  `HOME` and `--data-dir` in a `mktemp -d` directory and its own `--server-port` and
  `--host-daemon-port`, then point `BB_ICON_LIVE_RUNTIME_FILE` at the runtime file in that
  data directory. `NSHomeDirectory()` ignores `HOME`, so the override is the only way the
  test sees it; the token is read from the same directory. To check sign-in, turn it on in
  that bb only, with its own CLI pointed at it: `env -i HOME=<tmp>/home
  BB_SERVER_URL=http://127.0.0.1:<port> BB_DATA_DIR=<tmp>/data node
  node_modules/bb-app/dist/bb.js settings experiment serverRoutes true`, then `… access
  require-sign-in on`, and add `BB_ICON_LIVE_SIGN_IN_REQUIRED=1`. Never touch `~/.bb` or
  the running bb, and never turn sign-in on there.
- **The tray glyphs are generated, not committed.** `npm run icons` writes them into
  `BBIconPackage/Sources/BBIcon/Resources/TrayIcons/`, which is git-ignored except for a
  `.gitkeep`. The keep file is load-bearing: `Package.swift` declares that directory as a
  `.copy` resource, and SwiftPM refuses to build a target whose declared resource path does
  not exist — so ignoring the whole directory makes `swift build` *and* `swift test` fail
  on a fresh clone with an error that never mentions the generator. An empty directory
  builds fine and `TrayIcons.preflight()` names the real problem at launch. The file stems
  must equal `TrayViewModelBuilder.iconNames`; `make-icons.test.mjs` holds them together.
- **The bb mark is vendored, unmodified**, in `assets/bb-logo.svg`. `make-icons.mjs`
  records where it came from and how to re-vendor it.
- **Do not launch the app to check your work.** It can register a real login item, holds a live
  socket to your bb, and shares a bundle id with any installed copy.
- **There is no linter.** Don't assume `npm run lint` exists.
- **`scripts/` is build tooling and never ships**, so it is plain `.mjs`. It is still
  tested: `vitest.config.ts` includes `scripts/**/*.test.mjs`.

## Packaging

`npm run dist` regenerates the icons, then runs `scripts/native-bundle.mjs`, which builds
the Swift package in release for `arm64`, assembles `release/native/BBIcon.app` around it,
and renders the `.icns` from `assets/generated/icon.png`. The resource bundle holding the
tray icons goes into `Contents/Resources`, where `ResourceBundleLocator` looks first, and the
script checks every icon is there before signing: nothing uses `Bundle.module`, because
swift-6.1's generated accessor looks only beside the `.app` and at the absolute build path,
then calls `fatalError`, so a moved app would trap before its menu bar item existed. The
licence of every package linked into the app (`LINKED_PACKAGES`: BBConnectKit, MIT) is copied
from SwiftPM's checkout (in `SWIFTPM_BUILD_DIR` when that is set, as the build's is) into
`Contents/Resources/Licenses/` and checked before signing, because
the MIT notice must ship with every copy; the test holds that list to the packages
`Package.swift`'s shipped targets use, so a new dependency of `BBIconCore` or `BBIcon` needs
its licence added there. With no `--identity` (and no
`CODESIGN_IDENTITY`) it stops there, unsigned. With one it signs, and then notarizes unless
`--skip-notarize` is passed. The dmg and Homebrew cask are deferred; copy Paseo Icon's
pipeline when they are wanted.

The display name is `bb Icon`, the bundle is `BBIcon.app`, and the bundle id is
`br.eng.gustavo.bb-menubar`. The macOS floor is 14 and lives in three places that must
agree: `platforms` in `Package.swift`, `MIN_MACOS` in `native-bundle.mjs`, and the sentence
in `README.md`. `native-bundle.test.mjs` holds them together. BBConnectKit's own floor
(macOS 14) must not be above it.

## Things carried over from Paseo Icon

**Mutate before you claim coverage.** Before reporting a test as covering something, break
the thing it covers and confirm it goes red.

**Fixing a conversion is not fixing the arithmetic that consumes it.** When you fix a
value, look at every use of it.

**No agent can see a menu bar.** Icon appearance at Retina scale, click-through into bb,
the dimmed not-running state, and the login item's checkmark are verifiable only by a human
running the app. Say so plainly rather than narrating a check you did not perform.

## Known issues

- **The panel has no keyboard navigation**, inherited from Paseo Icon's window-style panel.
  ⌘Q still works.
- **A `/ws` that dies silently is noticed only after 45 s.** A socket can die without a
  close or an error reaching the app (a getbb.app relay drop did, 2026-12-09), and so can a
  bb that hangs while alive. Until the silence timeout runs out, the tray shows the last
  snapshot as `connected`; then it reconnects and re-fetches.
- **Opening a thread on a remote bb opens it on every client of that server.** bb's open
  endpoint has no per-client target, so a click switches bb windows on other Macs and the
  phone too. This is what `bb thread open` does, and it was accepted for v1.
- **The pairing migrates with Migration Assistant.** The item lives in the file-based login
  keychain (the data protection keychain needs an entitlement an unsigned build lacks),
  which ignores `kSecAttrAccessible`: it is never synced, but a new Mac set up from this
  one inherits it.
- **bb Icon cannot remove its own device from bb Connect.** getbb.app refuses a device's
  own `revoke-machine` (401); only the server's credential may revoke. So Forget, a
  replaced pairing, and a pairing whose save failed each leave a device listed at
  getbb.app/dashboard, holding a machine slot, and say so with a pointer to remove it
  there.
- **getbb.app/dashboard's "Remove N unused" also revokes bb Icon's pairing** once its
  device has been offline and unseen for 14 days (`MACHINE_UNUSED_AFTER_MS` in bb's
  `packages/connect-db`). It is marked seen when it mints a desktop session to watch the
  server, so a pairing sits idle whenever this Mac's own bb runs. The probe then names it revoked; the user pairs
  again by choosing Forget, then Connect to a remote bb… with a new machine code.
- **The relay's answer for an offline server has not been seen live.** The probe classifies
  it from bb's sources. The answers for a revoked pairing were seen on 2026-09-30 and match
  the design's table.
- One pairing per Mac, one server at a time. Several remote servers are deferred.
- Releases are cut by hand. The latest, v0.2.5, is published at
  https://github.com/gpambrozio/bb-menubar/releases/tag/v0.2.5. To cut one: tag `vX.Y.Z`
  on `main`, run `npm run dist` with the Developer ID identity, zip the app with
  `ditto -c -k --sequesterRsrc --keepParent release/native/BBIcon.app BBIcon-X.Y.Z.zip`,
  and `gh release create vX.Y.Z BBIcon-X.Y.Z.zip`. Without an identity `npm run dist`
  builds unsigned; every build is `arm64` only, with no auto-updater.
