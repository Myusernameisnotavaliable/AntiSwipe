# AntiSwipe

A tiny menu bar app for macOS that locks the swipes on your screen: press the
shortcut you choose and left and right swiping stops, so you stay where you are.
Press it again and swiping works normally.

- Lives in the menu bar as a small panel: no Dock icon, no window in the way.
- The menu bar icon is a lock, closed while swipes are blocked and open when they are not.
- Press the shortcut you choose to lock and unlock it: the default is ⌃⌥⌘L.
- Updates itself: when a new version is out, the panel offers it and puts it in place.
- Vertical scrolling is untouched; the only thing it ever fetches is the version
  file when it checks for updates.

AntiSwipe is free and open source, under the MIT licence. The source is at
<https://github.com/Myusernameisnotavaliable/AntiSwipe>; pull requests and issues
are welcome.

## Install

Download the latest zip from
[Releases](https://github.com/Myusernameisnotavaliable/AntiSwipe/releases), unzip it
and move `AntiSwipe.app` to your Applications folder.

The app is ad-hoc signed rather than notarized, so macOS may refuse the first open.
Right-click the app and choose **Open**, or run this once:

```bash
xattr -dr com.apple.quarantine /Applications/AntiSwipe.app
```

Switch it on and macOS asks for **Accessibility** access. That is how AntiSwipe sees
and filters the swipes; turn it on under Privacy & Security → Accessibility, then
flip the switch again.

## Build

Only the Command Line Tools are needed; full Xcode is not.

```bash
chmod +x build.sh
./build.sh
```

Output: `build/AntiSwipe.app` and `build/AntiSwipe.zip`, both universal (Apple
silicon and Intel), and `site/version.json` plus `site/downloads/AntiSwipe.zip` for
the download page and the app's updates.

`build.sh` draws the icon with `make_icon.swift` and signs the app ad-hoc. Set
`VERSION` at its top to the version the build is.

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

`site/` is a plain static site, `index.html` with `logo.svg`, `version.json` and
`downloads/AntiSwipe.zip`, and it needs no build step, so Cloudflare Pages can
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

## Notes

- A rebuild is a new app to macOS, so Accessibility access may need granting again
  after an update. A paid Apple Developer ID with notarization removes that.
- It leaves the system's three and four finger Space switching alone; that is a
  System Settings gesture.
- Sideways scrolling inside a page is blocked too while AntiSwipe is on.

## Files

| File | What it is |
| --- | --- |
| `AntiSwipe.swift` | The whole app: the swipe blocker, the shortcut, the updates, the menu bar panel |
| `make_icon.swift` | Draws the app icon |
| `build.sh` | Builds `build/AntiSwipe.app`, the zip and the site's version |
| `index.html` | Forwards a visit to the page in `site/` |
| `site/index.html` | The download page |
| `site/version.json` | The newest version, which the page and the app read |
| `site/downloads/AntiSwipe.zip` | The build the page and the app's updates serve |
| `site/logo.svg` | The mark on the page and the favicon |

## Licence

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Khizar Ali.
