# Degauss

Remember the degauss button on a CRT monitor? You pressed it, the relay went *clunk*, the tube hummed, and the whole picture twisted and swam in rainbows for a few seconds before snapping back crisp.

Degauss brings that button to your Mac. Press it and whatever is on your screen, live and still updating, gets degaussed.

![Degauss twisting a Wikipedia page into rainbow bands](docs/degauss.gif)

And because every kid who had a CRT also held a magnet to it at least once: turn on the magnet cursor and drag it across your screen. It leaves blotches behind, and only a degauss cleans them up.

![The magnet cursor leaving rainbow rings across the screen](docs/magnet.gif)

It's built on a model of the real circuit: a coil around the tube, a thermistor that chokes the current over a few seconds, and a relay that clacks open at the end. The sound is synthesized from the same current. Every press lands at a different point in the mains cycle, so no two degausses look or sound the same, and pressing again soon after is weaker, because the thermistor is still warm. Just like the real thing.

## Install

Paste this in Terminal:

```sh
curl -fsSL -o /tmp/Degauss.zip https://github.com/szanzibar/degauss/releases/latest/download/Degauss.zip && ditto -x -k /tmp/Degauss.zip /Applications && open /Applications/Degauss.app
```

Degauss then asks for Screen & System Audio Recording, which it needs to see what to bend. Turn it on in System Settings, quit Degauss from its menu bar icon and open it again.

Needs macOS 15 or later, on Apple silicon or Intel.

The app isn't notarized by Apple. Downloaded with `curl`, macOS opens it without asking. If you download the zip in a browser instead, macOS blocks it the first time: try to open it, then click Open Anyway in System Settings > Privacy & Security.

## Use

Degauss lives in the menu bar. Any of these press the button:

- Control-Option-Shift-Command-D, from any app.
- Open Degauss again from Spotlight, Launchpad or Finder.
- Degauss in its menu bar menu.

Control-Option-Shift-Command-M, or Magnet Cursor in the menu, brings a magnet to the glass. Do it again to pull the magnet away. The shortcuts use whichever keys type D and M in your keyboard layout, so they work on Dvorak too.

The menu also shows how warm the coil is and can open Degauss at login. With Reduce Motion on, you only hear it.

## Is it safe?

You shouldn't have to take our word for it, so here's how to check.

- **It's small.** The whole app is about 800 lines of Swift in [`Sources/Degauss`](Sources/Degauss), with no dependencies.
- **It never goes online.** There is no networking code in it. `grep -rn -E 'URLSession|Network|socket' Sources` finds nothing.
- **It only looks at your screen to bend it.** Screen Recording permission lets it copy the screen to the GPU, draw it through the effect in a click-through window, and throw each frame away. Nothing is saved. Protected video such as Netflix shows black while it runs.
- **The download is built from this code, by GitHub, in public.** Every release comes from the [Build workflow](.github/workflows/build.yml), and GitHub signs an attestation of the exact commit and workflow it came from. Check the zip you downloaded:

  ```sh
  gh attestation verify /tmp/Degauss.zip --repo szanzibar/degauss
  ```

- **Or don't download it at all.** Build it yourself from source, as below.

To remove it, quit it from the menu bar, delete it from Applications, and turn it off under Screen & System Audio Recording.

## Build

Needs only the Command Line Tools (`xcode-select --install`), not Xcode:

```sh
git clone https://github.com/szanzibar/degauss.git && cd degauss && ./build-app.sh && open build/Degauss.app
```

This writes `build/Degauss.app` and `build/Degauss.zip`, ad hoc signed. GitHub Actions runs the same script whenever the app changes, and publishes each such push to main as the latest release. macOS ties the Screen Recording grant to the signature, so every ad hoc rebuild asks again. Set `SIGN_IDENTITY` (and `SIGN_KEYCHAIN`) to sign with a fixed certificate and keep the grant.

`open -n build/Degauss.app --args --record <folder>` films the main display, sound included, whenever Degauss is drawing.
