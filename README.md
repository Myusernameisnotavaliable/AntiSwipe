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

Two settings decide the swipes, and AntiSwipe turns both off through the same
code path System Settings uses.

**Page swipes** — the two-finger swipe that goes back or forward in a browser —
are decided by one global preference, `AppleEnableSwipeNavigateWithScrolls`.
Writing it is not enough: an app keeps the copy it read when it started and goes
on swiping, which is why this took several tries to get right. AntiSwipe writes it
and then posts its change notification, and every running app picks the new value
up. Measured here: a process that still reported "on" straight after the write
reported "off" once the notification was posted.

**The swipe between desktops and full-screen apps** is a trackpad gesture. It is
changed through `MTTGestureBackEnd` in `PreferencePanesSupport` — the private class
the Trackpad pane itself calls. Called from AntiSwipe it moves the trackpad
driver's live gesture from on to off at once, with no login and no permission, and
writes the preferences so it stays that way.

Nothing here needs Accessibility, Input Monitoring or any other permission, and
AntiSwipe never asks for one.

The lock is not tied to the app running. Quitting AntiSwipe leaves both settings
off, and its next launch puts them back; only switching it off restores what your
Mac had before — on, off, or never set at all.

## Install

Download the latest zip from the [download page](https://antiswipe.pages.dev) or
from [Releases](https://github.com/Myusernameisnotavaliable/AntiSwipe/releases),
unzip it and move `AntiSwipe.app` to your Applications folder.

The app is ad-hoc signed rather than notarized, so macOS may refuse the first open.
Right-click the app and choose **Open**, or run this once:

```bash
xattr -dr com.apple.quarantine /Applications/AntiSwipe.app
```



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

- The switch stays where you left it, and so do the settings: quit AntiSwipe while
  it is on and your Mac stays locked against swipes. Its next launch locks again.
- To get the swipes back without AntiSwipe, turn the switch off when it is open,
  or turn **Swipe between pages** back on under System Settings → Trackpad → More
  Gestures and set the two "Swipe between full-screen applications" gestures back
  on under System Settings → Trackpad.
- It leaves the three- and four-finger *vertical* swipes (Mission Control and App
  Exposé) alone, and leaves sideways scrolling inside a page alone.
- There is no permission to grant, so nothing has to be re-granted after an update.

## Files

| File | What it is |
| --- | --- |
| `AntiSwipe.swift` | The whole app: the two swipe locks, the shortcut, the updates, the panel |
| `make_icon.swift` | Draws the app icon |
| `build.sh` | Builds `build/AntiSwipe.app`, the zip and the site's version |
| `index.html` | Forwards a visit to the page in `site/` |
| `site/index.html` | The download page |
| `site/version.json` | The newest version, which the page and the app read |
| `site/downloads/AntiSwipe.zip` | The build the page and the app's updates serve |
| `site/logo.svg` | The mark on the page and the favicon |

## Licence

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Khizar Ali.
