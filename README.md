# AntiSwipe

A tiny menu bar app for macOS that locks the swipes on your screen: press the
shortcut you choose and page swipes stop, and so does the swipe between desktops
and full-screen apps, so you stay where you are. Press it again and they work
normally. It stays as you left it: reopen it and it is still locked.

- Lives in the menu bar as a small panel: no Dock icon, no window in the way.
- The menu bar icon is a lock, closed while swipes are blocked and open when they are not.
- Press the shortcut you choose to lock and unlock it: the default is ⌃⌥⌘L.
- Updates itself: when a new version is out, the panel offers it and puts it in place.
- Vertical scrolling is untouched; the only thing it ever fetches is the version
  file when it checks for updates.

AntiSwipe is free and open source, under the MIT licence. The source is at
<https://github.com/Myusernameisnotavaliable/AntiSwipe>; pull requests and issues
are welcome.

## How the swipes are blocked

A browser starts a page swipe from the very first sideways scroll it receives, so
filtering scroll events afterwards is too late — by the time an event tap sees the
gesture, the page is already moving. What decides it is one system setting that
every swipe-tracking app asks AppKit for:

```
AppleEnableSwipeNavigateWithScrolls   —   "Swipe between pages"
```

Switched on, AntiSwipe sets it to off, and no app starts a page swipe while it is
on. Switched off, or quit, AntiSwipe puts it back exactly as it found it (on, off,
or never set at all), so it never leaves your Mac unable to swipe. A lock cannot
outlive the app either: if the last run was killed, the next launch puts the
setting back before doing anything else.

The swipe that carries you to another desktop or full-screen app is a different
setting, kept by the trackpad driver in `com.apple.AppleMultitouchTrackpad`:
`TrackpadThreeFingerHorizSwipeGesture` and `TrackpadFourFingerHorizSwipeGesture`.
Only the driver can change it while it runs, and only System Settings may ask it
to: an app that writes the preference alone is ignored until the driver next
starts. So AntiSwipe writes those keys while it is locked and puts them back when
it is not, and the panel says plainly that the desktop swipe stops at the next
login.

The app never asks for Input Monitoring. Nothing it does needs it, and it does not
prompt for anything: page swipes are blocked with no permission at all.

With Accessibility granted, a third layer runs: an event tap that blanks the
sideways part of every scroll, so sideways scrolling inside a page stops too. It is
an extra, never the thing the app depends on, and it is offered once in the panel
instead of being asked for.

## Install

Download the latest zip from the [download page](https://antiswipe.pages.dev) or
from [Releases](https://github.com/Myusernameisnotavaliable/AntiSwipe/releases),
unzip it and move `AntiSwipe.app` to your Applications folder.

The app is ad-hoc signed rather than notarized, so macOS may refuse the first open.
Right-click the app and choose **Open**, or run this once:

```bash
xattr -dr com.apple.quarantine /Applications/AntiSwipe.app
```

Nothing needs to be granted for the swipe lock itself. The panel offers
**Accessibility**, which adds the event filter, if you want it; page swipes are
blocked without it and AntiSwipe never asks twice.

## Build

Only the Command Line Tools are needed; full Xcode is not.

```bash
chmod +x build.sh
./build.sh
```

Output: `build/AntiSwipe.app` and `build/AntiSwipe.zip`, both universal (Apple
silicon and Intel), and `site/version.json` plus `site/downloads/AntiSwipe.zip` for
the download page and the app's updates.

`build.sh` builds and signs in a temporary folder, not in the project: a project
folder that syncs through iCloud or Dropbox gets `com.apple.FinderInfo` attached to
new files within seconds, which invalidates the signature and litters the zip with
`._` entries. Set `VERSION` at its top to the version the build is; the script
refuses to finish if the signature doesn't verify.

## Updates

The app updates itself. On launch, and from **Check for Updates** in the panel, it
reads `site/version.json`. When that names a newer version, the panel offers
**Update**, which downloads `site/downloads/AntiSwipe.zip`, swaps the app for it and
reopens it.

To publish a version:

1. Set `VERSION` in `build.sh` to the new number.
2. Run `./build.sh`: it writes that version into the app, `site/version.json` and
   `site/downloads/AntiSwipe.zip`.
3. Commit and push `site/`, and the page and every installed app pick it up.

The feed is
<https://raw.githubusercontent.com/Myusernameisnotavaliable/AntiSwipe/main/site/version.json>,
so updates work once the commit is pushed, even before the page is deployed.

## The download page

The page is live at <https://antiswipe.pages.dev>, and the zip at
<https://antiswipe.pages.dev/downloads/AntiSwipe.zip>.

`site/` is a plain static site — `index.html` with `logo.svg`, `version.json` and
`downloads/AntiSwipe.zip` — and it needs no build step, so Cloudflare Pages can
serve it as it is:

1. Workers & Pages → Create → Pages → Connect to Git, and pick this repository.
2. Framework preset **None**, build command empty, build output directory `site`.
3. Deploy. A project that already exists with another output directory changes it
   under Settings → Build configuration, then **Retry deployment**.

`index.html` at the repository root forwards a visit to the page in `site/`, so the
bare address works even while the project serves the repository root; the page is
then at <https://antiswipe.pages.dev/site/>.

`build.sh` refreshes `version.json` and the zip on every build, so the page's
Download button, the version it shows and the app's updates all serve the same
newest copy.

The page is drawn in Liquid Glass: translucent panes over a coloured backdrop, with
a bright rim and an inner light, and glass buttons. The app's panel is Liquid Glass
too on macOS 26 and later (`glassEffect` and `GlassEffectContainer`), and a plain
dark panel before that.

## Notes

- The switch stays where you left it: quit and reopen AntiSwipe and it is still on
  and still locked. Quitting gives the Mac's own swipes back meanwhile.
- A rebuild is a new app to macOS, so Accessibility access may need granting again
  after an update. A paid Apple Developer ID with notarization removes that.
- The swipe between desktops is a trackpad driver setting, so it takes effect at
  the next login, not the moment you flip the switch. Page swipes stop at once.
- If you quit AntiSwipe by force, the swipes come back the next time it launches.
  To get them back without launching it, turn **Swipe between pages** back on under
  System Settings → Trackpad → More Gestures.

## Files

| File | What it is |
| --- | --- |
| `AntiSwipe.swift` | The whole app: the page-swipe lock, the scroll filter, the shortcut, the updates, the panel |
| `make_icon.swift` | Draws the app icon |
| `build.sh` | Builds `build/AntiSwipe.app`, the zip and the site's version |
| `index.html` | Forwards a visit to the page in `site/` |
| `site/index.html` | The download page |
| `site/version.json` | The newest version, which the page and the app read |
| `site/downloads/AntiSwipe.zip` | The build the page and the app's updates serve |
| `site/logo.svg` | The mark on the page and the favicon |

## Licence

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Khizar Ali.
