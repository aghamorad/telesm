# Telesm: Location Spoofer

A tiny native macOS app that puts a connected iPhone's GPS somewhere else, with one button per place.

**طلسم** — a talisman. Something you hold to be somewhere you are not.

## Why I made it

Faking the iPhone's location from the Mac means typing a `pymobiledevice3` command with the right coordinates, the right device UDID, and a tunnel flag, every single time. I wanted two or three places I go back to, each behind a button.

So this is a small SwiftUI window: plug the iPhone in, hit **New York City**, **London**, or **St Antony's College**, and the phone's location services follow. **Real GPS (stop faking)** clears it.

## What it does

- Detects attached devices over USB, distinguishing a failed/malformed scan from a confirmed empty inventory. If multiple devices are present, choose the intended phone explicitly.
- Sets the simulated location through `pymobiledevice3 developer dvt simulate-location set`.
- Uses `--userspace`, which builds the iOS 17+ RemoteServiceDiscovery tunnel in-process in pure Python — so the app needs **no root and no admin prompt**.
- Shows the last line of the tool's output when something fails, rather than a generic error.
- Owns at most one asynchronous action per visible window; bounds subprocess output and cancels/reaps its own direct child on timeout or close. A tool acknowledgement is not proof of actual GPS state.

## Requirements

- macOS 14 or later
- An iPhone on iOS 17+, connected by USB, unlocked, and trusted
- [`pymobiledevice3`](https://github.com/doronz88/pymobiledevice3), installed with `pipx install pymobiledevice3`

The app looks for the binary at `~/.local/bin`, then `/opt/homebrew/bin`, then `/usr/local/bin`.

## Build

```bash
./scripts/build_app.sh --out-dir /tmp/telesm-private-build
```

Produces `/tmp/telesm-private-build/Telesm.app` from exact committed inputs. The build refuses an existing output, stages and verifies its native ad-hoc signature, and stamps source commit/tree before publication. This is a private QA candidate, not an installed or notarized release. Do not start it during offline QA; use only your own authorized test device for physical acceptance.

The icon master is `Resources/AppIconSource.png`. `scripts/make_icon.sh` writes `Resources/AppIcon.icns` from it: `prepare_icon.swift` crops to the artwork's solid bounds, scales it to fill the full 1024 canvas, and backs the corners with the artwork's own border colour. The icon has to be full-bleed and fully opaque — macOS draws a pale plinth behind anything with transparent edges, which leaves the artwork looking like a small square inside a bigger one. Replace the source and re-run to change the icon; pass another file as the first argument to try one out.

## Adding a place

Add a `Spot` in [`Sources/Telesm/Phone.swift`](Sources/Telesm/Phone.swift) and list it in [`ContentView.swift`](Sources/Telesm/ContentView.swift).

## Notes

The location is simulated at the developer-service level, so it disappears when the phone reboots or the cable is pulled. It is intended for testing your own device — apps that check for simulated location will notice.
