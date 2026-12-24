# Mural

One picture across all your displays, placed exactly where you want it.

Mural is a small native wallpaper app for Apple silicon Macs (macOS 14 or later). It is written in Swift with no third-party code.
It is inspired by Fresco by Håkan Stenholm (Glimmir Software), and is an independent rewrite that shares no code with it.

## What it does

- **Spans any arrangement of displays.** Mixed sizes, resolutions and positions all work, and each display gets its own file at native resolution. You don't need to turn off "Displays have separate Spaces".
- **Lets you position the picture.** Drag, pinch or scroll on a live preview of your displays. What gets cropped shows as a faint ghost.
- **Hides the bezels.** The bezel gap slider skips the strip of picture behind the display edges, so lines run straight across.
- **Handles one picture per display.** Drop several images at once, or hold Option while dropping to choose a display.
- **Layers images.** Combine several pictures with opacity and a background color, then export the result as PNG or PDF.
- **Remembers your setup.** When you plug in or unplug a display, the wallpaper is refitted, and it returns to how it was when the display comes back.
- **Keeps your images handy.** Add folders to the sidebar, and save murals to switch between them from the menu bar.

Mural stays in the menu bar after you close its window. It has to be running to refit the wallpaper or to cover other Spaces, so consider turning on **Launch at Login** in its menu.

With **Show on All Spaces** on (the default), Mural sets its picture on each Space as you visit it. Turn it off if you want different wallpapers on different Spaces.

## Controls

| Action | How |
| --- | --- |
| Move | Drag, two-finger scroll, or arrow keys (Shift for bigger steps) |
| Resize | Pinch, mouse wheel, ⌘-scroll, corner handles, or + and − |
| Move without snapping | Hold ⌘ while dragging |
| Use an image on one display | Hold ⌥ while dropping, or right-click a thumbnail |
| Set wallpaper | ⌘↩ |
| Save | ⌘S |

## Install

Download `Mural.zip` from [Releases](https://github.com/gtharp/Mural/releases), or from the latest [build](https://github.com/gtharp/Mural/actions) if there is no release yet, and move `Mural.app` to Applications.

These builds aren't notarized by Apple, so macOS blocks the first launch. Open System Settings → Privacy & Security and click **Open Anyway**.

## Build

You need Xcode 16 or later, or its Command Line Tools.

```bash
scripts/build.sh
```

That creates `build/Mural.app`. To work in Xcode, open `Package.swift`. Run the tests with `swift test`.

Pushing a tag such as `v1.0.0` publishes a release with the built app.

## Code

- `Sources/MuralCore`: display layout, geometry and the document model, with no AppKit
- `Sources/Mural`: the app. `Compositor` draws both the preview and the wallpaper, and `Desktop` talks to macOS

Your data is in `~/Library/Application Support/Mural`.
