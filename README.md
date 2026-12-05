# AntiSwipe

A tiny menu bar app for macOS that locks you to the screen you are on. Press the
shortcut you choose and three things stop: page swipes in any browser, the
three- and four-finger swipes between desktops and full-screen apps, and Mission
Control — including F3 and Control with the up arrow. Press the shortcut again
and they all work normally. The locks stay as you left them: quit and reopen and
they are still locked.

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

Three things decide whether you can leave the screen you are on, and AntiSwipe
turns all of them off through the same calls System Settings makes.

**Page swipes** — the two-finger swipe that goes back or forward in a browser —
are decided by one global preference, `AppleEnableSwipeNavigateWithScrolls`.
Writing it is not enough: an app keeps the copy it read when it started and goes
on swiping, which is why this took several tries to get right. AntiSwipe writes it
and then posts its change notification, and every running app picks the new value
up. Measured here: a process that still reported "on" straight after the write
reported "off" once the notification was posted.

**The swipes between desktops, full-screen apps and Mission Control** are trackpad
gestures: three or four fingers sideways, and three or four fingers up. They are
changed through `MTTGestureBackEnd` in `PreferencePanesSupport` — the private class
the Trackpad pane itself calls — one setter per gesture
(`setThreeFingerHorizSwipe:`, `setFourFingerVertSwipe:` and so on). Called from
AntiSwipe they move the trackpad driver's live gesture from on to off at once,
with no login and no permission, and write the preferences so it stays that way.

**Mission Control itself** — what F3 and Control with the up arrow open — is one of
macOS's own system shortcuts. `CGSSetSymbolicHotKeyEnabled` in SkyLight turns hot
key 32 off live, with no permission; measured here it went off and on again while
every other system shortcut stayed exactly as it was. The turn is written to
`com.apple.symbolichotkeys` as well, so it survives a restart.

**The F3 key** is the exception that needs one permission. This keyboard sends its
whole function row as a single vendor-defined report, so there is no per-key HID
usage to remap, and macOS opens Mission Control from the key it decodes. An event
tap is the only place an app can drop it, so F3 needs Accessibility; with it
granted a small tap drops the function row's key by its type — the media keys
`ev_keymap.h` lists (sound, brightness, mute, play and the rest) are let through,
anything else is dropped — and also drops F3 as a standard function key. Every key
type it sees is logged once, so an unexpected one is named exactly. Without
Accessibility everything except F3 still works.

Nothing here needs Input Monitoring or any other permission. Accessibility is only
for the F3 key. Grant it once: the app is signed with a certificate of its own, so
macOS ties the grant to that certificate and it is kept across updates.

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

It signs with the **AntiSwipe Signing** certificate when the keychain has one, and
ad-hoc otherwise. That matters: a permission macOS grants is tied to the app's
signing identity, so with a certificate it is turned on once and kept through every
update, while an ad-hoc app has to be granted again after each one. To make the
certificate, trust it for code signing, and sign once by hand:

```bash
openssl req -x509 -newkey rsa:2048 -nodes -keyout as.key -out as.crt -days 3650 \
  -subj "/CN=AntiSwipe Signing" -addext "extendedKeyUsage=critical,codeSigning" \
  -addext "keyUsage=critical,digitalSignature" -addext "basicConstraints=critical,CA:false"
openssl pkcs12 -export -inkey as.key -in as.crt -out as.p12 -passout pass:antiswipe
security import as.p12 -k ~/Library/Keychains/login.keychain-db -P antiswipe -T /usr/bin/codesign
security add-trusted-cert -p codeSign -k ~/Library/Keychains/login.keychain-db as.crt
```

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
  or use System Settings → Trackpad to turn **Swipe between pages** and the
  "Swipe between full-screen applications" gestures back on, and System Settings →
  Keyboard → Keyboard Shortcuts → Mission Control to turn that shortcut back on.
- It leaves sideways scrolling inside a page alone, and leaves App Exposé (Swipe up
  again, or F10) and Show Desktop alone.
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
