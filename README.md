# Desktop Namer

Name your macOS desktops and see those names in a small floating strip.

![Rendered illustration of the strip with four example names](docs/preview.png)

*Illustration drawn by the app’s own renderer with example names on a synthetic background. Real glass depends on your desktop.*

Desktop Namer is a small native AppKit app. Each desktop (Space) gets a label, the current one is lit with flowing silver, and clicking another label asks macOS to go there. Your names appear in the strip and the menu bar. Apple’s own labels in Mission Control don’t change. The app has no dependencies, makes no network requests and needs no special permissions.

> **Early release.** See [Limitations](#limitations) and [Testing](#testing) before relying on it.

## Build and run

You need macOS 14 or later and the Swift 6 toolchain from Xcode or the Command Line Tools.

```sh
./build.sh
open "build/Desktop Namer.app"
```

The script compiles for your Mac’s CPU and applies a local ad hoc signature. There is no notarized download.

## Use

- **Name desktops:** the editor opens on first launch. Click the menu-bar item or the pencil to rename the current desktop later.
- **Visit each desktop once after launch.** A desktop gets its strip and pencil on the first visit. After that its label becomes clickable.
- **Switch:** click another label. If macOS doesn’t confirm the switch, the strip shows the Control–arrow shortcut instead.
- **Move the strip:** drag the six dots. Double-click them to reset. Every desktop uses the same position.
- **Reorder names:** use the arrows in the editor. Only names move, never desktops or windows.
- **Hide the strip or quit:** open the app again while it is running to bring up the editor.
- **Strip missing?** Right-click the pencil to rebuild it.

Reduce Motion stops the silver’s movement. Reduce Transparency and Increase Contrast switch to a plain selection.

## Limitations

- **Not pinned like picture-in-picture.** macOS slides app windows along with their desktop. Each desktop has its own strip, so the next one arrives as the old one leaves.
- **First visits are slower.** After launch, a desktop gets its strip only once macOS reports that you’ve arrived. Full-screen Spaces are designed to work this way on every visit.
- **Mission Control keeps Apple’s labels.** There is no public way to rename “Desktop 1”, and the strip may not be visible there.
- **Switching is best effort.** Desktop Namer focuses its own window on the target desktop. macOS decides whether to follow.
- **It relies on two undocumented, read-only system functions** (`SLSMainConnectionID` and `SLSCopyManagedDisplaySpaces`) to read the desktop list. A macOS update could break them. The app then shows “Desktop Namer ?” and removes the strip rather than guessing. This also makes it a poor fit for the Mac App Store.
- **A deleted desktop’s name stays in the settings file.** A new desktop starts without a name.

## Privacy

Names and the strip position are stored only on your Mac, in `~/Library/Application Support/io.github.camgitt.DesktopNamer/`. The app never captures the screen, reads other apps’ windows, or requests Accessibility, Screen Recording, Input Monitoring or Automation access. Anyone who can see your screen can read the names.

## Testing

```sh
./test.sh          # names, desktop parsing, timing, placement
./test-layout.sh   # hidden windows, drawing, simulated switches
```

Both suites use temporary files and example names. They read the list of desktops, but open no visible windows and never change desktops. `./test.sh --ui` is optional and does open windows.

- **Not proven by the tests:** what stays visible on screen during a real switch. The suites simulate switches and check window state, not the picture on your display. After changing `Sources/Strips.swift`, check a few real switches by eye.
- **Checked by hand in SpaceNamer 1.17, not in this build:** ordinary desktop switches on one Apple silicon Mac with a single display and macOS 27.2. SpaceNamer 1.17 uses the same strip code. This Desktop Namer build itself has not been launched.
- **Not tested:** macOS 14 to 26, Intel Macs and multiple displays. Full-screen Spaces have only been simulated, and this version hasn’t been checked in Mission Control.

## Code map

| File | Role |
| --- | --- |
| `Spaces.swift` | Desktop list, names, layout, saved position |
| `Monitor.swift` | Notices desktop changes |
| `Controller.swift` | App lifecycle, menu bar, rename |
| `Strips.swift` | One strip per desktop |
| `Pencils.swift` | One pencil per desktop, used for switching |
| `StripView.swift` | Labels and animation timing |
| `LiquidMetal.swift` | Liquid-metal motion and drawing |
| `Views.swift`, `GlassSelection.swift` | Editor and controls |

## License and credits

**No license is in effect yet.** MIT is proposed in [`LICENSE.draft`](LICENSE.draft), pending confirmation of ownership.

The code was written with AI coding assistants. An early version of the silver effect was inspired by [“QUICKSILVER - Abstract Metal 8K Poster Elements”](https://dribbble.com/shots/27871254-QUICKSILVER-Abstract-Metal-8K-Poster-Elements) by uffo on Dribbble, and was later replaced. No artwork from that pack is included, and this credit says nothing about its license terms. The effect here is drawn entirely in code.

## Remove

Quit Desktop Namer, then delete the app and `~/Library/Application Support/io.github.camgitt.DesktopNamer/`. It adds no login item and changes no system settings.
