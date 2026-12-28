<p align="center"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/hero.jpg"><img src="docs/hero.webp" alt="Concept art: five blades of coloured glass fanning out over a grid of blank white app tiles" width="100%"></picture></p>

# Leopad

[简体中文](README.zh-CN.md)

A full-screen app launcher for macOS, in the spirit of the classic Launchpad. Pinch to open it, swipe through your apps, type to search, spread to close. The interface is built with the system's Liquid Glass.

Requires macOS 26 or later; developed and tested on macOS 27.2. Leopad is currently distributed as source only, so you need Xcode to build it.

## Features

- **Pages and folders.** Drag to rearrange, drop one app on another to make a folder.
- **Trackpad gestures.** Pinch with four or five fingers to open, spread to close, swipe with two to turn pages.
- **Search as you type.** Apps (including pinyin and initials for Chinese names), files, calculations and the web.
- **Delete in place.** Hold an icon until it jiggles, then click ✕. The app goes to the Trash.
- **All and Recents.** Every app, or the ones you used last.
- **Your look.** Desktop or photo background, with adjustable blur, darkening and glass.

The interface is in English or Simplified Chinese, following your system language by default.

## Build

Open `Leopad.xcodeproj` in Xcode and run it, or:

```bash
xcodebuild -project Leopad.xcodeproj -scheme Leopad -configuration Release -derivedDataPath build build
```

The app is then at `build/Build/Products/Release/Leopad.app`. The project file is generated from `project.yml`; run `xcodegen` after adding or removing source files.

## Controls

| Action | How |
| --- | --- |
| Open or close | ⌃⌥L (configurable), the app or its Dock icon, a hot corner, a four or five finger pinch, `leopad://toggle` |
| Turn pages | Two-finger swipe, mouse drag or wheel, ⌘← ⌘→, Page Up / Page Down, ⌘1 to ⌘9, the page dots |
| Select and open | Arrow keys, then Return; ⌘Return shows the app in Finder |
| Search | Just start typing |
| Organise | Drag to reorder, drag to the screen edge to change page, stack apps to make a folder, click a folder's title to rename it, tidy-up button (right of the search field on the All tab) to fill gaps on earlier pages, with undo |
| Delete | Hold an icon, or hold ⌥, then click ✕ and confirm |
| Change the look | The buttons at the top right |
| Close | Esc, click an empty area, or spread two, four or five fingers |

## Good to know

- **The pinch gesture** has no public system-wide API. Leopad reads the trackpad through the private MultitouchSupport framework (`TrackpadPinch` in `Sources/Triggers.swift`), so a macOS update could break it, and an App Store build would have to leave it out. Turn off the system's own pinch for opening Apps first, under Trackpad › More Gestures.
- **Show Desktop** uses the same spread gesture that closes Leopad. The setting "Pause the Show Desktop gesture while Leopad is open" (off by default) turns the system gesture off through an undocumented Dock call and restores it when Leopad closes. If Leopad ever quits unexpectedly, open it once more to restore the gesture.
- **Background blur** uses an undocumented window server call.
- **Spotlight** cannot be embedded in other apps. File search queries the same index; if indexing is off on your Mac, only file names are searched.
- **System apps** cannot be deleted.

## Code

- `Layout.swift`: pages and folders as plain value types, with unit tests
- `Model.swift`: interface state, search and deletion
- `Overlay.swift`: the full-screen window, keyboard and swipes; `Pointer.swift`: clicks, long presses and drags
- `Triggers.swift`: shortcut, hot corner and pinch; `AppScanner.swift`: finding apps and files
- `Views.swift`, `SettingsView.swift`, `Background.swift`: the interface
- `Label.swift`: app names drawn ahead of time, because live shadows slow down paging
- `SelfTest.swift`: debug builds only; set `LEOPAD_SELFTEST=<output folder>` to drive the real window and check the results

The layout is stored in `~/Library/Application Support/Leopad/layout.json`.

## License

[MIT](LICENSE)
