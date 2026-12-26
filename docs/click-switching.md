# Clicks that switch and add desktops

**This is an optional extra. It’s off until you turn it on, and Desktop Namer never asks for access at launch.** Naming, the strip and the menu bar work the same without it.

## What it does

When it’s on, clicking a name in the strip presses your Mission Control shortcut for you. To go two desktops to the right, it presses Control–Right twice. macOS makes the switch, just as if you’d pressed the keys.

Clicking **+** opens Mission Control, presses its own button for a new desktop, then closes it again. You’ll see Mission Control appear for a moment.

When it’s off, clicking a name shows you which shortcut to press. Clicking **+** just opens Mission Control, so you can press Apple’s + yourself. That needs no access.

## Turn it on

1. Right-click Desktop Namer in the menu bar and choose **Let Clicks Switch and Add Desktops**. The same switch is in the name editor and in the menu you get by clicking your current desktop’s name.
2. Desktop Namer explains what it needs. Choose **Continue…**, or **Not Now** to leave everything as it was.
3. macOS shows its own prompt. Turn on Desktop Namer in System Settings.

In the menu, a checkmark means it’s on. A dash means it’s on but macOS hasn’t given access yet.

## Turn it off

Choose **Let Clicks Switch and Add Desktops** again. It stops right away, and the choice is remembered. You don’t need to change anything in System Settings.

To take back the macOS access as well, open System Settings → Privacy & Security and turn off Desktop Namer in the list named below.

## Why macOS asks for so much

This project knows of no documented macOS call that lets an app change or add desktops. So Desktop Namer presses your shortcut, or Mission Control’s own button, instead. macOS restricts apps that do that for you. The access is the same kind that automation and window tools use, and its name depends on your version:

| macOS | Name in Privacy & Security |
| --- | --- |
| 14 to 26 | Accessibility |
| 27.0 to 27.2 | Device Control and Data Access |
| 27.3 and later | System & App Protection Override |

**The access really is broad.** It can let an app control your Mac and see what’s in other apps. On macOS 27.3 and later, Apple says that letting an app bypass protections can open all your data, windows and keystrokes to it. macOS gives this to the whole app, not to these two actions. What follows is what this code does with it, not a limit that macOS enforces.

Sources: [Apple: Allow accessibility apps to access your Mac](https://support.apple.com/guide/mac-help/mh43185/mac), [Apple: Privacy & Security settings](https://support.apple.com/guide/mac-help/mchl211c911f/mac), [Microsoft: names by macOS version](https://learn.microsoft.com/en-us/purview/endpoint-dlp-macos-27-changes).

## What the code does

Each row names the code to read and the test that covers it. “Choice test”, “route test” and “plus test” are in [`Tests/main.swift`](../Tests/main.swift). “Menu test” is `verifyMenu` in [`Tests/Layout/main.swift`](../Tests/Layout/main.swift). “Source check” is at the end of [`test.sh`](../test.sh).

| Behavior | Code | Covered by |
| --- | --- | --- |
| Starts off. A missing or damaged choice counts as off | `ClickSwitching.init` | Choice test |
| Asks macOS only after you turn it on and choose Continue | `ClickSwitching.turnOn`, `askAgain` | Choice test, menu test |
| Presses nothing unless it’s on and macOS allows it | `ClickSwitching.isReady`, `DesktopSwitcher.go` | Choice test, route test |
| Turning it off works while macOS access stays on, and stops a trip already under way | `ClickSwitching.turnOff`, `DesktopSwitcher.repeatPress` | Choice test, menu test |
| Uses only your “Move left a space”, “Move right a space” and “Switch to Desktop” shortcuts | `Hotkey.parse`, `DesktopRoute.find` | Route test |
| Sends key presses from one place | `DesktopSwitcher.post` | Source check |
| Reads the Dock’s Mission Control elements (names and display number), and presses only its add button | `MissionControl.pressAdd` | Source check, for where the code is. The real button isn’t tested |
| Presses the add button at most once per click, even if macOS reports a problem | `DesktopAdder.finish` | Plus test |
| Without access, **+** only opens Mission Control | `DesktopAdder.add` | Plus test, menu test |
| Keeps the choice in `options.json`, apart from your names | `ClickSwitching.save` | Choice test |

The code is in [`ClickSwitching.swift`](../Sources/ClickSwitching.swift), [`Switcher.swift`](../Sources/Switcher.swift) and [`DesktopAdder.swift`](../Sources/DesktopAdder.swift). The names of Mission Control’s elements were learned from the open-source [Hammerspoon](https://github.com/Hammerspoon/hammerspoon) project. No code was copied from it.

## Check it yourself

You build the app from this source, so you can read exactly what it does. These commands show every place that asks for access, sends a key press or uses the Dock’s buttons:

```sh
grep -rn "AXIsProcessTrusted" Sources
grep -rn "post(tap:" Sources
grep -rn "AXUIElement" Sources
./test.sh && ./test-layout.sh
```

## What this doesn’t prove

- **Not a security audit.** This describes the code in this version. The source check is a text search, and it can miss code written another way.
- **The access stays broad.** macOS won’t stop a changed or tampered copy of the app from using it for something else.
- **Tests don’t press real keys.** They record the presses. The explanation, Apple’s prompt and System Settings aren’t tested automatically.
- **Live checks are small.** Three clicks made by an AI-controlled mouse switched desktops correctly in local build 0.2.0, on one Mac with macOS 27.2. That wasn’t an independent human check. Two were one step and one was two steps. Version 0.4.0 keeps that key-press code. With clicks off, an AI-controlled mouse checked the options menu in 0.4.0. It checked the shortcut hint and **+** only in an earlier 0.4.0 test build that wasn’t identical to what this source builds. Nothing with clicks on has been checked live in 0.4.0, including adding a desktop.

## Limitations

- **Your shortcuts must be on.** If you’ve turned them off in System Settings → Keyboard → Keyboard Shortcuts → Mission Control, a click shows the hint instead.
- **Far desktops take several presses.** If macOS drops one, Desktop Namer tries once more to finish the trip. With one display, turning on “Switch to Desktop 1” and so on lets it go straight there.
- **+ relies on undocumented names.** A macOS update could change what Mission Control calls its button. If it isn’t found in about two seconds, Mission Control stays open so you can add the desktop yourself. macOS also limits how many desktops you can have.
- **Rebuilding can reset the access.** The local signature changes with each build, so you may need to turn Desktop Namer off and on again in System Settings.
- **Not tested:** macOS 14 to 26, macOS 27.3 and later, and more than one display. On 27.3, it isn’t known whether choosing specific apps is enough.
- **A narrower request may exist.** macOS also has a call for sending events only, `CGRequestPostEventAccess`. It hasn’t been tried here.
