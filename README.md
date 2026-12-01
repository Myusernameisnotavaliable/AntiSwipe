# AntiSwipe

A tiny menu bar app for macOS that stops two-finger back and forward swipes from
taking you off the page you are on. Flip it on with a shortcut you record and your
trackpad stops navigating; flip it off and swipes work normally again.

- Lives in the menu bar as a small panel: no Dock icon, no window in the way.
- The menu bar icon is a lock, closed while swipes are blocked and open when they are not.
- A shortcut you record toggles it. The default is ⌃⌥⌘L.
- Vertical scrolling is untouched, and nothing is recorded or sent anywhere.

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
silicon and Intel).

`build.sh` draws the icon with `make_icon.swift` and signs the app ad-hoc.

## The download page

`site/` is a plain static site, `index.html` and `logo.svg`, and it needs no build
step, so Cloudflare Pages can serve it as it is:

1. Workers & Pages → Create → Pages → Connect to Git, and pick this repository.
2. Framework preset **None**, build command empty, build output directory `site`.
3. Deploy.

The Download button on the page points at this repository's newest release, so
publish one before handing the link out: **Releases → Draft a new release**, tag
`v1.0.0`, and attach `build/AntiSwipe.zip` under that name.

## Notes

- A rebuild is a new app to macOS, so Accessibility access may need granting again
  after an update. A paid Apple Developer ID with notarization removes that.
- It leaves the system's three and four finger Space switching alone; that is a
  System Settings gesture.
- Sideways scrolling inside a page is blocked too while AntiSwipe is on.

## Files

| File | What it is |
| --- | --- |
| `AntiSwipe.swift` | The whole app: the swipe blocker, the shortcut, the menu bar panel |
| `make_icon.swift` | Draws the app icon |
| `build.sh` | Builds `build/AntiSwipe.app` and the zip |
| `site/index.html` | The download page |
| `site/logo.svg` | The mark on the page and the favicon |

## Licence

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Khizar Ali.
