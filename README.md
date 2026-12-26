# Desktop Namer

Name your macOS desktops and see those names in a small floating strip.

![Rendered illustration of the strip with four example names](docs/preview.png)

*Illustration drawn by the app’s own renderer with example names on a synthetic background. It shows an earlier version, without the + button. Real glass depends on your desktop.*

Desktop Namer is a small native AppKit app. Each desktop (Space) gets a label, the current one is lit with flowing silver, and the strip shows how to reach the others. Your names appear in the strip and the menu bar. Apple’s own labels in Mission Control don’t change. The app has no dependencies, makes no network requests and needs no special permissions. Letting clicks switch and add desktops is an optional extra, and it’s off until you turn it on.

> **Early release.** See [Limitations](#limitations) and [Testing](#testing) before relying on it.

## Build and run

You need macOS 14 or later and the Swift 6 toolchain from Xcode or the Command Line Tools.

```sh
./build.sh
open "build/Desktop Namer.app"
```

The script compiles for your Mac’s CPU and applies a local ad hoc signature. There is no notarized download. To keep the app, copy `build/Desktop Namer.app` to your Applications folder and open it from there.

## Use

- **Name desktops:** the editor opens on first launch. Click the menu-bar item or the pencil to rename the current desktop later.
- **Switch desktops:** use Control–Left or Control–Right as usual. Clicking a name shows the shortcut that gets you there.
- **Add a desktop:** click **+**. It opens Mission Control, where you press Apple’s own +.
- **Your current desktop:** click its name for options: rename, edit all names, add a desktop or hide the strip.
- **Let clicks do it for you (optional):** right-click the menu-bar item and choose **Let Clicks Switch and Add Desktops**. Clicking a name then goes there, and **+** adds the desktop itself. macOS requires broad access for this, so Desktop Namer explains it first. Choose the same item to turn it off. [How it works, and what it can’t promise](docs/click-switching.md).
- **Move the strip:** drag the six dots. Double-click them to reset. Every desktop uses the same position.
- **Reorder names:** use the arrows in the editor. Only names move, never desktops or windows.
- **Hide the strip or quit:** open the app again while it is running to bring up the editor.
- **Strip missing?** Right-click the pencil to rebuild it.

Reduce Motion stops the silver’s movement. Reduce Transparency and Increase Contrast switch to a plain selection.

## Limitations

- **Not pinned like picture-in-picture.** macOS slides app windows along with their desktop. Each desktop has its own strip, so the next one arrives as the old one leaves.
- **First visits are slower.** After launch, a desktop gets its strip only once macOS reports that you’ve arrived. Full-screen Spaces are designed to work this way on every visit.
- **Mission Control keeps Apple’s labels.** There is no public way to rename “Desktop 1”, and the strip may not be visible there.
- **Letting clicks act has its own limits.** It needs broad macOS access and working Mission Control shortcuts, and rebuilding the app can reset the access. See [the details](docs/click-switching.md#limitations).
- **It relies on two undocumented, read-only system functions** (`SLSMainConnectionID` and `SLSCopyManagedDisplaySpaces`) to read the desktop list. A macOS update could break them. The app then shows “Desktop Namer ?” and removes the strip rather than guessing. This also makes it a poor fit for the Mac App Store.
- **A deleted desktop’s name stays in the settings file.** A new desktop starts without a name.

## Privacy

Names, the strip position and your choice about clicks are stored only on your Mac, in `~/Library/Application Support/io.github.camgitt.DesktopNamer/`. The app never captures the screen or requests Screen Recording, Input Monitoring or Automation access. If you let clicks act for you, macOS gives the app broader access than it needs. The app then reads parts of the Dock’s Mission Control screen to find the + button. [This page](docs/click-switching.md) shows what the code does with that access. Anyone who can see your screen can read the names.

## Testing

```sh
./test.sh          # names, desktop parsing, timing, placement, click switching
./test-layout.sh   # hidden windows, drawing, simulated switches, the menu
```

Both suites use temporary files and example names. They read the list of desktops, but open no visible windows, press no keys, ask for no permissions and never change desktops. `./test.sh --ui` is optional and does open windows.

- **Not proven by the tests:** what stays visible on screen during a real switch. The suites simulate switches and check window state, not the picture on your display. After changing `Sources/Strips.swift`, check a few real switches by eye.
- **Checked live in 0.4.0, with clicks off:** on one Apple silicon Mac with a single display and macOS 27.2, using an AI-controlled mouse. The strip showed every name and **+**, and clicking the current name opened its menu.
- **Checked live only in an earlier 0.4.0 test build:** another name showed the shortcut hint, and **+** opened Mission Control without adding a desktop. Esc didn’t visibly close Mission Control in that check, but clicking a desktop did. The cause isn’t known. That test build wasn’t identical to what this source builds.
- **Checked live in earlier versions:** local build 0.2.0 switched desktops correctly on three clicks made by an AI-controlled mouse, and the strip and highlight reappeared after each one. Ordinary switches were also checked in SpaceNamer 1.17, which has nearly the same strip code.
- **Not checked live:** anything in 0.4.0 with clicks turned on. That includes switching, adding a desktop with **+**, the explanation and Apple’s prompt. Automated tests simulate the key presses and Mission Control. The AI-controlled checks above aren’t independent human checks.
- **Not tested:** macOS 14 to 26, macOS 27.3 and later, Intel Macs and multiple displays. Full-screen Spaces have only been simulated.

## Code map

| File | Role |
| --- | --- |
| `Spaces.swift` | Desktop list, names, layout, saved position |
| `Monitor.swift` | Notices desktop changes |
| `ClickSwitching.swift` | The optional on/off choice and the access it needs |
| `Switcher.swift` | Finds and presses the switching shortcut |
| `DesktopAdder.swift` | The + button |
| `Controller.swift` | App lifecycle, menu bar, rename |
| `Strips.swift` | One strip per desktop |
| `Pencils.swift` | One pencil per desktop, for renaming and restoring the strip |
| `StripView.swift` | Labels and animation timing |
| `LiquidMetal.swift` | Liquid-metal motion and drawing |
| `Views.swift`, `GlassSelection.swift` | Editor and controls |

## License and credits

Desktop Namer is released under the [MIT License](LICENSE).

The code was written with AI coding assistants. An early version of the silver effect was inspired by [“QUICKSILVER - Abstract Metal 8K Poster Elements”](https://dribbble.com/shots/27871254-QUICKSILVER-Abstract-Metal-8K-Poster-Elements) by uffo on Dribbble, and was later replaced. No artwork from that pack is included, and this credit says nothing about its license terms. The effect here is drawn entirely in code.

## Remove

Quit Desktop Namer, then delete the app and `~/Library/Application Support/io.github.camgitt.DesktopNamer/`. It adds no login item and changes no system settings.
