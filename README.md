# bb Icon

A menu-bar indicator for [bb](https://getbb.app) threads on macOS. It shows
whether any thread on this Mac's bb — or on a bb running on another Mac — needs
you, and opens a thread in the bb desktop app when you click it — no window, no
Dock icon.

It is the bb counterpart of
[Paseo Icon](https://github.com/gpambrozio/paseo-menubar), and works the same
way. It is a status indicator and launcher; it never runs agents itself.

Licensed under AGPL-3.0-or-later. See [LICENSE](LICENSE).

## What it shows

The tray icon is the glyph of the most urgent bucket any thread is in, with a
count beside it. The menu groups threads in this order:

| Section | A thread lands here when |
| --- | --- |
| **Needs input** | an agent is waiting on you |
| **Failed** | it ended in an error you have not looked at |
| **Ready to review** | it finished and you have not looked at it |
| **Working** | an agent is running |
| **Done** | everything else — including finished threads you have already read |

"Looked at" is bb's own unread marker: opening a thread in bb, or marking it
read, moves it out of Failed or Ready to review into Done.

Only **Needs input**, **Failed**, and **Ready to review** are counted, so the
count disappears once everything left is running or done. Each row shows the
thread's title and its project; clicking it brings bb forward on that thread.
A section longer than fifteen rows ends in an `…and N more` row that opens bb.

Below the threads, a status line says whether bb Icon is connected, and to
which bb. When the bb app is not running, the icon stays in the menu bar,
dimmed, and the menu says **bb is not running** with a row to open it. Anything
that goes wrong is named in its own row rather than hidden.

## Requirements

- The [bb desktop app](https://getbb.app), installed on the same Mac. When bb
  runs its own server here, bb Icon finds it through the file bb writes at
  `~/.bb/bb-app-runtime.json`, with nothing to configure. When this Mac's bb is
  a client of a bb on another Mac, pair bb Icon with that one instead (see
  [Watching bb on another Mac](#watching-bb-on-another-mac)).
- macOS 14 or later.
- An Apple Silicon Mac. Builds are `arm64` only.

bb Icon talks to parts of bb that are not a published API. It is built against
bb 0.52.0; a later bb may change them, and when it does bb Icon names the
failure in its menu rather than going quiet.

If you turn on **Require sign-in** in bb (Settings → Devices, with the
"Multiple server routes and device sign-in" experiment), bb Icon still gets in
with nothing to set up: like bb's own command-line tool, it presents the local
access token bb keeps in `~/.bb/local-access-token`, and only to the bb on this
Mac. It never sends that token anywhere else, including to a bb on another Mac.

## Watching bb on another Mac

If this Mac's bb app is a client of a bb server on another Mac, reached through
bb Connect at `https://<name>.getbb.app`, this Mac has no bb server of its own
and bb Icon says **bb is not running**. Pair it with that server instead:

1. Get a machine code from the bb you want to watch. In any bb window, open
   **Settings → Mobile → Add mobile device**. Or, on the Mac running the bb
   server, run:

   ```bash
   bb connect machine-code
   ```

   A code lasts 10 minutes and works once.
2. In bb Icon's menu, choose **Connect to a remote bb…**, paste the code (or
   the JSON that `bb connect machine-code --json` prints), and click
   **Connect**.

bb Icon becomes its own device on your bb Connect account, listed at
getbb.app/dashboard under this Mac's name (the one in System Settings → General
→ Sharing, which bb Icon sends to getbb.app when it pairs), and the status line
names the server:
`<name> · connected`. Its credential is kept in your login keychain and
nowhere else. After bb Icon is rebuilt or updated, macOS may ask whether it may
use that keychain item.

- **This Mac's own bb comes first.** Whenever bb runs its own server on this
  Mac, bb Icon watches that one and keeps the pairing for later.
- **Clicking a thread opens it on every bb client of that server** — bb windows
  on other Macs and the phone switch to it too. bb has no way to open a thread
  in just one window.
- **When the server cannot be reached**, the menu says why: the pairing was
  revoked, the Mac running the server is asleep or bb is closed there, or
  getbb.app itself could not be reached. bb Icon keeps retrying on its own.
- **getbb.app/dashboard's Remove N unused button removes bb Icon too** once it
  has gone 14 days without watching the server, for instance because this
  Mac's own bb was running. The menu then says bb Connect no longer accepts the
  pairing. To pair again, choose **Forget `<name>`…**, then **Forget**, and
  pair with a new machine code as above.
- **To stop watching it**, choose **Forget `<name>`…**. bb Icon stops watching
  it and deletes the credential from your keychain. bb Connect does not let a
  device remove itself, so bb Icon stays listed as a device at
  getbb.app/dashboard, using one of your machine slots, until you remove it
  there; **Forget and Open getbb.app/dashboard** takes you straight to it.

One remote bb at a time.

## Install

Download `BBIcon-0.3.0.zip` from the
[v0.3.0 release](https://github.com/gpambrozio/bb-menubar/releases/tag/v0.3.0),
unzip it, and drag `BBIcon.app` into `/Applications`. It is signed and
notarized, so it opens on any Mac without a Gatekeeper prompt. It needs macOS
14 or later on Apple Silicon.

Or build the app from a clone:

```bash
npm install
npm run dist
```

The build fetches [BBConnectKit](https://github.com/gpambrozio/BBConnectKit), the Swift package
that holds bb Icon's bb Connect code. It is a private repository for now, so building needs git
credentials for github.com that can read it (for example, run `gh auth setup-git` once).

That generates the icons, builds the Swift package in release mode, and writes
an unsigned `release/native/BBIcon.app`. Drag it into `/Applications` and open
it. A build made on the Mac that runs it opens directly. Copied to another Mac
(downloaded, AirDropped, shared), the unsigned app is blocked on first launch:
allow it with **Open Anyway** in System Settings → Privacy & Security (on
macOS 14, right-click the app and choose **Open** also works).

With a Developer ID certificate, `npm run dist` also signs and notarizes the
app, which then opens on any Mac without that step:

```bash
export APPLE_ID=…                       # the Apple account's email
export APPLE_APP_SPECIFIC_PASSWORD=…    # an app-specific password from appleid.apple.com
export APPLE_TEAM_ID=…                  # the 10-character team id
npm run dist -- --identity "Developer ID Application: …"
```

The identity can also come from `CODESIGN_IDENTITY`. `--skip-notarize` signs
without notarizing, which needs none of the `APPLE_*` variables, but macOS
still blocks that build's first launch on another Mac.

To remove it, quit it from its menu and delete the app. If it was paired with a
remote bb, choose **Forget** first so the device leaves your bb Connect
account.

## Development

The app is a Swift package in `BBIconPackage/`. What is left at the root is
build tooling under `scripts/`. bb Connect pairing, sessions, the relay probe, and the
Keychain store come from [BBConnectKit](https://github.com/gpambrozio/BBConnectKit), a
package dependency (private for now: see above).

```bash
npm install
npm run icons                               # tray glyphs and the app icon
swift run --package-path BBIconPackage BBIcon
npm run typecheck
npm test                                    # the scripts suite, then swift test
npx vitest run                              # the scripts suite only
BB_ICON_LIVE=1 swift test --package-path BBIconPackage --filter LiveBBTests
BB_ICON_LIVE_REMOTE=1 swift test --package-path BBIconPackage --filter LiveRemoteTests
npm run dist                                # an unsigned release/native/BBIcon.app
npm run dist -- --identity "Developer ID Application: ..." --skip-notarize
```

The tray glyphs are generated by `npm run icons` and are not committed. The
directory they land in is, empty, because the package declares it as a
resource and will not build without it — a clone that skips the icon step
builds and tests fine, and the app names the missing glyph at launch.

On macOS with Homebrew's `libvips` installed, `npm install` needs
`SHARP_IGNORE_GLOBAL_LIBVIPS=1` set, or `sharp` tries to build against the
Homebrew copy and fails.

## Design

`docs/superpowers/` holds the design this app was built from and the plan that
followed it. The design binds; the plan is kept as a record. [AGENTS.md](AGENTS.md)
covers the conventions.
