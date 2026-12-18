# Degauss

I think a lot of you have been affected, like I have, by unwanted magnetic fields that keep building up, causing distressing artifacts on your screen while trying to get work done. That's why I built a tool to degauss your screen as a dedicated Mac app. The stray magnetic fields can build up anywhere, and we need to cover all our bases. Since I began regularly degaussing, my deep feelings of gloom, headaches, and sparkles in my peripheral vision have all resolved!

![Degauss clearing stray magnetic fields from a Wikipedia page](docs/degauss.gif)

## How it works

Degauss uses the same technique CRT monitors trusted for decades. A coil around the tube carries alternating current from the mains. A thermistor in series heats up and chokes that current over a few seconds, so the field swings back and forth while it shrinks to nothing, and takes the stray magnetism with it. Then the relay clacks open. You'll hear all of it: the clack, the hum of the steel, and the relay dropping out.

Every treatment closes the relay at a different point in the mains cycle, so no two degausses look or sound alike. Degauss works out whether your mains runs at 50 or 60 Hz from your time zone. Don't overdo it: a second degauss right after the first does nothing, and one within half a minute is weaker, because the thermistor is still warm.

## Magnet cursor

Sometimes you may want to see how bad you can mess up the screen before it breaks, or before your dad yells at you to stop breaking the screen.

![The magnet cursor leaving rainbow rings across the screen](docs/magnet.gif)

Press Control-Option-Shift-Command-M to bring a magnet to the glass, and drag it around. Press it again to pull the magnet away. The damage stays after the magnet is gone, so degauss when you're done, or when you hear your dad coming.

## Install

Treatment is one Terminal command away:

```sh
curl -fsSL -o /tmp/Degauss.zip https://github.com/szanzibar/degauss/releases/latest/download/Degauss.zip && ditto -x -k /tmp/Degauss.zip /Applications && open /Applications/Degauss.app
```

Degauss then asks for Screen & System Audio Recording, because it can't degauss what it can't see. Turn it on in System Settings, quit Degauss from its menu bar icon and open it again.

Needs macOS 15 or later, on Apple silicon or Intel.

The app isn't notarized by Apple. Downloaded with `curl`, macOS opens it without asking. If you download the zip in a browser instead, macOS blocks it the first time: try to open it, then click Open Anyway in System Settings > Privacy & Security.

## Dosage

Degauss lives in your menu bar, ready whenever the fields build up. To degauss:

- Press Control-Option-Shift-Command-D, from any app.
- Open Degauss again from Spotlight, Launchpad or Finder.
- Pick Degauss in its menu bar menu.

The shortcuts use whichever keys type D and M in your keyboard layout, so they work on Dvorak too. The menu shows how warm the coil is and can open Degauss at login, for daily protection. With Reduce Motion on, you only hear it.

## Is it safe?

Degauss is non-invasive, and you shouldn't have to take my word for it:

- **It's small.** The whole app is about 800 lines of Swift in [`Sources/Degauss`](Sources/Degauss), with no dependencies.
- **It never goes online.** There is no networking code in it. `grep -rn -E 'URLSession|Network|socket' Sources` finds nothing.
- **It only looks at your screen to bend it.** Screen Recording permission lets it copy the screen to the GPU, draw it through the effect in a click-through window, and throw each frame away. Nothing is saved. Protected video such as Netflix shows black while it runs.
- **The download is built from this code, by GitHub, in public.** Every release comes from the [Build workflow](.github/workflows/build.yml), and GitHub signs an attestation of the exact commit and workflow it came from. Check the zip you downloaded:

  ```sh
  gh attestation verify /tmp/Degauss.zip --repo szanzibar/degauss
  ```

- **Or don't download it at all.** Build it yourself from source, as below.

To stop treatment, quit it from the menu bar, delete it from Applications, and turn it off under Screen & System Audio Recording. Side effects may include nostalgia.

## Build

Needs only the Command Line Tools (`xcode-select --install`), not Xcode:

```sh
git clone https://github.com/szanzibar/degauss.git && cd degauss && ./build-app.sh && open build/Degauss.app
```

This writes `build/Degauss.app` and `build/Degauss.zip`, ad hoc signed. GitHub Actions runs the same script whenever the app changes, and publishes each such push to main as the latest release. macOS ties the Screen Recording grant to the signature, so every ad hoc rebuild asks again. Set `SIGN_IDENTITY` (and `SIGN_KEYCHAIN`) to sign with a fixed certificate and keep the grant.

`open -n build/Degauss.app --args --record <folder>` films the main display, sound included, whenever Degauss is drawing.
