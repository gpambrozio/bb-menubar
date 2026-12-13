# Changelog

Notable changes to bb Icon. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Entries describe what changed for someone running the app. Refactors, tests, and
documentation are left to the git history.

## [0.3.0] — 2026-12-12

bb Icon now shares its bb Connect code with bb's other apps, through
BBConnectKit. Your pairing with a remote bb carries over on its own, but going
back to 0.2.x afterwards means pairing again.

### Changed

- The first time 0.3.0 runs, it moves your pairing with a remote bb to a new
  place in the Keychain. Nothing to do: it keeps watching the same bb. **Going
  back to 0.2.5 or earlier after that** finds no pairing, so you choose
  **Connect to a remote bb…** and paste a machine code again.
- If you went back to 0.2.5, paired again, and then updated, bb Icon watches the
  pairing 0.2.5 made last. When that leaves an earlier device behind, it tells
  you once, at launch, that getbb.app may still list it, with a button to remove
  it at getbb.app/dashboard.
- If the Keychain holds more than one pairing and bb Icon cannot tell which one
  you meant — or holds one beside another it cannot read — the menu says so and
  asks you to connect again, instead of picking one.
- A Keychain failure now reads "Could not save a bb Connect pairing in the
  Keychain: …", still naming the error code.
- bb Icon now includes BBConnectKit's MIT licence.
- Built on BBConnectKit 0.2.0.

### Fixed

- **Connect to a remote bb…** now accepts a pasted link that carries the machine
  code (`?code=…`), not only the bare code. A code for anything other than
  getbb.app is still refused, and the refusal now names where it points.

## [0.2.5] — 2026-12-10

Keeps working when bb is set to require sign-in.

### Fixed

- With **Require sign-in** turned on in bb 0.52 (Settings → Devices), bb Icon was
  refused by the bb on this Mac and its menu showed only "bb now requires
  authentication". It now presents the local access token bb keeps for programs
  on this Mac, as bb's own command-line tool does, and only to the bb on this
  Mac. There is nothing to set up, and with sign-in not required nothing changes.
  That token never goes through a proxy set up in System Settings, and a bb
  address written as an IPv4-mapped one (`::ffff:127.0.0.1`) gets it as it does
  from bb's command-line tool.

### Changed

- Built against bb 0.52.0, checked against its sources and against a fresh
  bb 0.52.0 started just for the test, with sign-in required and without.

## [0.2.4] — 2026-12-09

bb Icon no longer gets stuck showing old threads after its connection to bb
quietly drops.

### Fixed

- When watching a bb on another Mac, the connection through getbb.app could
  drop without bb Icon noticing. The icon then kept showing whatever it last
  saw (a thread still **Working** hours after it finished, say) until bb Icon
  was quit and opened again. bb Icon now checks every 30 seconds that bb is
  still answering, and after 45 seconds without a word it reconnects and
  catches up. The same check covers a bb on this Mac that stops responding.

## [0.2.3] — 2026-12-02

Catches up with bb 0.51: a child thread that just finished moves up the list as
it does in bb's sidebar, and a thread that failed before it could start says so.

### Changed

- Built against bb 0.51.0, checked against its sources and against a fresh
  bb 0.51.0 started just for the test.
- A thread under **Failed** whose workspace bb could not set up now says
  `setup failed`, so it does not read as an agent that ran and failed.

### Fixed

- A child thread, one started by another thread, could sit below older sibling
  threads in **Done** and **Ready to review** right after it finished. bb 0.51
  lists a child by when its status last changed as well as by when it last
  needed you, and bb Icon now does too.

## [0.2.2] — 2026-11-18

Threads under **Working** now appear in the same order as in bb's sidebar.

### Fixed

- **Working** listed every thread by when it last needed you, so an older
  thread that started a new turn could jump ahead of newer ones. bb puts
  threads in the middle of a turn first, newest first, and bb Icon now does too.

## [0.2.1] — 2026-11-12

bb Icon now tells getbb.app which Mac it is, so you can find it among your
devices.

### Changed

- Pairing with a remote bb now sends this Mac's name (the one in **System
  Settings → General → Sharing**) to getbb.app, so getbb.app/dashboard lists
  bb Icon under that name instead of as an unnamed device.

## [0.2.0] — 2026-11-12

Catches up with bb 0.49: the menu no longer shows work running on a Mac that
has gone to sleep, and pairing with a remote bb points to where bb now keeps
its machine codes.

### Changed

- Built against bb 0.49.0.
- A thread whose Mac went offline in the middle of its work — a laptop that went
  to sleep, say — now says **machine offline** beside its project. It stays
  under **Working**, because it picks up again when that Mac comes back, but the
  icon no longer shows work running for it all night.

### Fixed

- **Connect to a remote bb…** told you to turn on a bb setting that bb 0.45
  removed, and to look for the machine code where bb no longer shows it. It now
  points to **Settings → Mobile → Add mobile device**, or `bb connect
  machine-code` on the Mac running bb.

## [0.1.0] — 2026-09-30

The first version. bb Icon puts a small icon in your Mac's menu bar that tells you,
at a glance, whether any of your bb threads needs you.

**Requires macOS 14 (Sonoma) or later, an Apple Silicon Mac, and the bb desktop
app.**

### Added

- A menu bar icon that changes to show the most urgent thing across your bb
  threads — something waiting for your answer, something that failed, something
  finished and waiting for you to look at it, or work still running — with a
  count of the threads that need you.
- A menu listing your threads under **Needs input**, **Failed**, **Ready to
  review**, **Working**, and **Done**, each with its title and project.
- Click a thread in the menu to jump straight to it in bb.
- The icon updates within about a second when anything changes in bb — no
  refreshing.
- When bb is closed, the icon stays but dims, and the menu says **bb is not
  running** with a button to open it. It picks back up by itself when bb comes
  back.
- A **Start at login** option, so the icon is there whenever you log in.
- Nothing to set up for the bb on your Mac: bb Icon finds it on its own.
- Watch a bb running on another Mac. If your bb app connects to a bb on another
  Mac through bb Connect, choose **Connect to a remote bb…** and paste a machine
  code from that bb (Settings → Remote access → Add mobile device). The menu then
  shows that bb's threads, and names it in the status line. The bb on your own
  Mac always comes first when it is running.
- **Forget** a remote bb to stop watching it. bb Connect does not let bb Icon
  remove itself from your devices, so Forget tells you it is still listed at
  getbb.app/dashboard and offers to open that page, where you remove it.
- When a remote bb cannot be reached, the menu says why — the pairing was
  revoked, the other Mac is asleep or bb is closed there, or bb Connect is
  unreachable — and bb Icon keeps trying on its own.
- When something goes wrong — bb changed in a way this version cannot read, or a
  thread could not be opened — the menu says what happened instead of quietly
  showing nothing.

### Known limitations

- Clicking a thread from a remote bb opens it in every bb app connected to that
  bb, on every Mac and phone, not only on this Mac.
- Only one remote bb can be watched at a time.
- Forgetting a remote bb leaves bb Icon listed as a device at
  getbb.app/dashboard until you remove it there.
- The menu cannot be navigated with the keyboard.

[Unreleased]: https://github.com/gpambrozio/bb-menubar/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/gpambrozio/bb-menubar/releases/tag/v0.3.0
[0.2.5]: https://github.com/gpambrozio/bb-menubar/releases/tag/v0.2.5
[0.2.4]: https://github.com/gpambrozio/bb-menubar/releases/tag/v0.2.4
[0.2.3]: https://github.com/gpambrozio/bb-menubar/releases/tag/v0.2.3
[0.2.2]: https://github.com/gpambrozio/bb-menubar/releases/tag/v0.2.2
[0.2.1]: https://github.com/gpambrozio/bb-menubar/releases/tag/v0.2.1
[0.2.0]: https://github.com/gpambrozio/bb-menubar/releases/tag/v0.2.0
[0.1.0]: https://github.com/gpambrozio/bb-menubar/releases/tag/v0.1.0
