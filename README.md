<img alt="The ScrollZone window: a Magic Mouse seen from above with its right half marked as a red zone, a finger in the zone, and the label “Scroll ignored · 75% from left · 65% from back”" src="docs/social-preview.png" />

[![Build](https://github.com/dazecoop/scrollzone/actions/workflows/build.yml/badge.svg)](https://github.com/dazecoop/scrollzone/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/dazecoop/scrollzone?label=release&color=D93A3F)](https://github.com/dazecoop/scrollzone/releases/latest)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-0A0A0C)
![Swift](https://img.shields.io/badge/swift-6-F05138)
![Licence](https://img.shields.io/badge/licence-MIT-2F7DD1)

# ScrollZone

ScrollZone ignores Magic Mouse scrolls that start in part of the mouse's
surface.

The whole top of a Magic Mouse is a touch surface, so a finger resting on it to
click can nudge the page when it moves. ScrollZone lets you mark part of that
surface as a dead zone. Scrolls that start there are dropped; everything else
works as before.

It's free and open source (MIT), runs in the background with no menu bar icon,
and never makes a network request.

> ScrollZone is an independent project. It is not affiliated with, endorsed by,
> or supported by Apple.

## What it does

- **A zone you draw.** The right half by default. Drag the zone's edges, move
  it, or draw a new one anywhere on the mouse; edges snap to halves and thirds.
  Presets for left half, left third and right half.
- **Whole gestures, decided at the start.** When a scroll begins, ScrollZone
  checks where your fingers are. If every finger on the mouse is in the zone,
  the whole gesture is dropped, momentum included. A scroll that starts outside
  the zone is never cut off halfway, even if the finger slides into it.
- **Only the Magic Mouse.** Trackpad scrolls and wheel mice are left alone, and
  clicks are never touched.
- **Live view.** The window shows the mouse with your fingers on it as you
  touch, click and scroll, and says whether a scroll would be ignored and where
  it started.
- **Battery.** The mouse's battery level, as in the Bluetooth menu.
- **Stays out of the way.** No menu bar icon. The Dock icon shows only while the
  window is open; close it and ScrollZone keeps working in the background. It
  can start at login.

<img alt="The ScrollZone window in light and dark appearance, side by side" src="docs/preview-light-dark.png" />

## Install

<a href="https://github.com/dazecoop/scrollzone/releases/latest">
  <img src="docs/download-macos.png" alt="Download for macOS" width="236">
</a>

1. Download `ScrollZone-1.0.0.dmg` from the
   [latest release](https://github.com/dazecoop/scrollzone/releases/latest).
2. Open it and drag **ScrollZone** into **Applications**.
3. Open ScrollZone.

### First launch

ScrollZone isn't notarized by Apple, so macOS blocks it the first time and says
it *could not verify ScrollZone is free of malware*. That only means it wasn't
checked by Apple; you clear it once:

1. Try to open ScrollZone. macOS blocks it.
2. Open **System Settings › Privacy & Security** and scroll to **Security**.
3. Click **Open Anyway**, then confirm.

Then ScrollZone asks for **Accessibility** access: turn it on in
**System Settings › Privacy & Security › Accessibility**. That's what lets it
drop a scroll before apps see it. The window shows a warning until it's on.

### Build it yourself

Building needs only Apple's Command Line Tools (no Xcode), and an app you build
yourself isn't blocked on first launch:

```bash
xcode-select --install                      # if you don't have them yet
git clone https://github.com/dazecoop/scrollzone.git
cd scrollzone
./make-signing-identity.sh                  # optional, see below
./build-app.sh --install                    # builds and copies to /Applications
open /Applications/ScrollZone.app
```

`make-signing-identity.sh` creates a self-signed certificate in a private
keychain inside the repo (`.signing/`, not committed). Builds signed with it keep
their Accessibility permission when you rebuild; without it, each build is
ad-hoc signed and macOS treats it as a new app.

## Using it

- **Open ScrollZone** (from Applications or Spotlight) to show the window. If
  it's already running in the background, opening it again shows the window.
- **Close the window** to send it to the background. Blocking keeps working.
- **Quit** with the Quit button, or ⌘Q while the window is open.
- **Start at login** is a switch in the window. At login it starts in the
  background without opening the window.
- **Turn blocking off** with the first switch, without quitting.

## How it works

The touch surface isn't visible to apps through public APIs. ScrollZone reads
finger positions from Apple's private `MultitouchSupport` framework, the same
one tools like MiddleClick use, as positions from 0 to 1 across and along the
surface.

A [Quartz event tap](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate(tap:place:options:eventsofinterest:callback:userinfo:))
sees every scroll event before apps do. Magic Mouse scrolls are continuous and
arrive in phases (may begin, began, changed, ended, then momentum). On *may
begin* and *began* ScrollZone checks the fingers on the mouse; if they are all
inside the zone it drops that event and the rest of the gesture. Dropping events
is what needs Accessibility access.

The tap only listens for scroll events. While the window is open, a second,
listen-only tap notes clicks for the live view; it can't delay or change them,
and it's removed when the window closes. Mouse connects and disconnects come
from IOKit notifications, and the battery level from the IORegistry, which is
read only while the window is open.

## Performance

ScrollZone spends nearly all its time in the background, so that's what it's
tuned for. Measured on a MacBook Pro (Apple M5 Pro, macOS 27.2) during normal
use, with the stats and flags described under [Development](#development);
“before” is the first working version.

**In the background** (window closed):

| | Before | Now |
|---|---|---|
| Memory | 41 MB | 11 MB |
| CPU while you're not scrolling | timer wake-ups every minute | none: it only wakes for scroll events and mouse connects |
| Work per scroll event | 4.3 µs | 3 µs (the zone check itself: 750 ns → 26 ns) |
| Clicks | every click passed through ScrollZone's tap | clicks never pass through it |

Each scroll event still makes one trip through ScrollZone's event tap. That hop
usually takes 0.1–0.25 ms, sometimes 2–5 ms; a tap that does nothing at all
showed the same pattern, so it's the cost of any event tap rather than
ScrollZone's work. Keeping ScrollZone out of App Nap was also tried and made no
difference, so it's left to macOS.

**With the window open** (live view, `--live` demo window):

| | Before | Now |
|---|---|---|
| Drawing one frame of the live view | 15 ms | 0.3 ms |
| CPU, finger resting | 16% | 0.3% |
| CPU, finger moving | 19% | 5% |
| Memory | 155–177 MB | 53 MB |

The mouse artwork, zone and handles are rendered once into a bitmap; only the
fingers are drawn each frame, and only when they move. The window and its
views are released when it closes.

## Privacy

- No network requests, no analytics.
- Finger positions are kept in memory only while needed and never written
  anywhere.
- Settings (the zone and the on/off switch) are in the app's preferences,
  `local.scrollzone.ScrollZone`.

## Limitations

- `MultitouchSupport` is private, so a macOS update could change it. If it stops
  reporting fingers, ScrollZone stops ignoring scrolls: it never blocks
  scrolling it can't account for.
- Magic Mouse only, one rectangular zone.

## Troubleshooting

- **The Accessibility warning won't go away**, even though ScrollZone is switched
  on in System Settings: the permission belongs to an older build. Remove
  ScrollZone from the list with “–” and add it again, or run
  `tccutil reset Accessibility local.scrollzone.ScrollZone` and reopen the app.
- **“No Magic Mouse found”:** check it's connected in the Bluetooth menu.
  ScrollZone picks it up as soon as it connects.

## Development

```bash
./build-app.sh [--open] [--install]   # build build/ScrollZone.app (and copy to /Applications)
./make-dmg.sh                         # build/ScrollZone-<version>.dmg for a release
scripts/capture.sh                    # screenshots of the window with example data
swift scripts/compose.swift           # the images in docs/
```

The app binary takes a few flags for development:

| Flag | What it does |
|---|---|
| `--background` | Start without opening the window, as at login |
| `--bench` | Time the hot paths (touch parsing, the scroll decision, drawing) and quit |
| `--snapshot out.png` | Render the window to a PNG and quit; add `--demo` for example data, `--dark` for dark appearance |
| `--snapshot - --demo --live` | Keep a demo window open offscreen, without taking focus (used by `capture.sh`) |
| `--measure-latency` | Add a listen-only tap after ScrollZone's to time the delay it adds to each scroll (shown in the stats below) |
| `--ax-status out.txt` | Write what macOS grants the app (run it with `open -n ScrollZone.app --args …`) |

While it runs, `kill -USR1 $(pgrep -x ScrollZone)` writes its CPU time, memory
and how long scroll events spend in the tap to
`~/Library/Logs/ScrollZone-stats.txt`.

Sources are plain AppKit and SwiftUI files built with `swiftc`, no Xcode project:

| File | What's in it |
|---|---|
| `Touch.swift` | Finger positions from `MultitouchSupport`, mouse connects |
| `Blocker.swift` | The event tap, the zone and settings |
| `SurfaceView.swift` | The live mouse view and zone editing |
| `UI.swift`, `Controls.swift` | The settings side of the window |
| `Battery.swift` | Battery level from the IORegistry |
| `Stats.swift`, `Bench.swift` | Performance numbers |

## License

MIT. See [LICENSE](LICENSE).

## Not affiliated with Apple

ScrollZone is an independent, unofficial project. It is not affiliated with,
endorsed by, or supported by Apple. Magic Mouse and macOS are trademarks of
Apple Inc., registered in the U.S. and other countries.
