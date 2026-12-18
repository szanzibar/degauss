# Degauss

Presses the degauss button of a CRT on your Mac. Whatever is on screen twists, bends and shows rainbow bands for a few seconds, with the relay clack and hum, then settles. The screen keeps updating underneath.

The coil current holds for 0.8 s, a thermistor chokes it until it fades out, the relay opens at 4 s, and a second press soon after is weaker because the thermistor is still warm. Mains is 60 Hz in the Americas and 50 Hz elsewhere, by time zone. Each press closes the relay at a random point in the mains cycle, so no two look or sound the same.

## Install

Paste this in Terminal:

```sh
curl -fsSL -o /tmp/Degauss.zip https://github.com/szanzibar/degauss/releases/latest/download/Degauss.zip && ditto -x -k /tmp/Degauss.zip /Applications && open /Applications/Degauss.app
```

The app isn't notarized. Downloaded with `curl`, it carries no quarantine flag, so macOS opens it without asking. Downloaded in a browser, macOS blocks it the first time: open it once, then click Open Anyway in System Settings > Privacy & Security.

Degauss then asks for Screen & System Audio Recording. Turn it on in System Settings, quit Degauss from its menu bar icon and open it again.

Needs macOS 15 or later, on Apple silicon or Intel.

## Use

Degauss lives in the menu bar. Any of these press the button:

- Control-Option-Shift-Command-D, from any app. D is the key that types D in your keyboard layout, so it also works on Dvorak.
- Open Degauss again from Spotlight, Launchpad or Finder.
- Degauss in its menu bar menu.

Magnet Cursor in the menu, or Control-Option-Shift-Command-M, turns the cursor into a magnet brought to the glass. The picture twists into rainbow rings around it, and wherever it passes it magnetizes the tube. Turning the magnet off pulls it away from the glass, so its rings widen and fade. The blotches it left stay until you degauss.

The menu shows how warm the coil is and can open Degauss at login. With Reduce Motion on, you only hear it. Protected video such as Netflix shows black while it runs.

## Build

Needs only the Command Line Tools, not Xcode:

```sh
./build-app.sh
```

This writes `build/Degauss.app` and `build/Degauss.zip`, ad hoc signed. GitHub Actions runs the same script on every push, and publishes each push to main as the latest release. macOS ties the Screen Recording grant to the signature, so every ad hoc rebuild asks again. Set `SIGN_IDENTITY` (and `SIGN_KEYCHAIN`) to sign with a fixed certificate and keep the grant.

`open -n Degauss.app --args --record <folder>` also films the main display, sound included, whenever Degauss is drawing.
