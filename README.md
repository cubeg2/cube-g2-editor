# Cube G2 Editor: Nord Modular G2 editor for Mac

A modern, free and open-source patch editor for the **Clavia Nord Modular G2**,
made for macOS on Apple silicon (M1 and newer).

**[Website](https://cubeg2.github.io)** ·
**[Download](https://github.com/cubeg2/cube-g2-editor/releases/latest)** ·
**[Discord](https://discord.gg/2kUhfYRa2t)**

[![Cube G2 Editor on a Mac: a Nord Modular G2 performance with modules and cables, the Patch Mutator, DSP Load, Parameter Pages and the on-screen keyboard](https://cubeg2.github.io/assets/editor-main.jpg)](https://cubeg2.github.io)

Cube G2 Editor keeps the familiar layout and workflow of the original G2 editor,
so patches look and behave the way G2 players know them, and runs natively on
current Macs.

> **Version 1.0.1** is developed and tested on a real Nord Modular G2. If something
> doesn't work, looks wrong or feels awkward, please
> [tell me](#feedback-and-bug-reports).
>
> **Tip:** Synth ▸ Download Banks from G2… saves all your banks to your Mac.

## Download

**[Download the latest release](https://github.com/cubeg2/cube-g2-editor/releases/latest)**
(`Cube-G2-Editor-<version>.dmg`)

📄 **Shortcuts & Tricks:** a free PDF with keyboard shortcuts and tips.
[Join the Cube G2 Discord](https://discord.gg/2kUhfYRa2t) to download it.

What changed in each version: [release notes](Sources/G2EditorApp/Resources/ReleaseNotes.md)
(also in the app, under Settings ▸ Updates).

Requirements:

- macOS 15 Sequoia or later
- A Mac with Apple silicon (M1 or newer). Intel Macs are not supported.
- Nord Modular G2 with OS 1.62, connected over USB. Works with the G2
  keyboard and the G2 Engine. The G2X should work too, but I don't have one to test
  it, especially its two global wheels.

## Installing

1. Open the `.dmg` file and drag **Cube G2 Editor** to **Applications**.
2. Open the app. macOS says it can't check the app for malware. Click **Done**.
3. Open **System Settings ▸ Privacy & Security**, scroll down and click
   **Open Anyway**.

You only need to do this once for every new version. Your settings and patches
stay when you update.

The first start may take a moment: the editor draws pictures of all the modules and
makes a list of the patches in your folder. It does this once, and then it works
much faster.

*Why?* Cube G2 Editor is an independent app that isn't registered with Apple, so
macOS can't verify it automatically. This is common for free, independent
software.

The editor checks GitHub for new versions and the editor's website for short news
once a day (Settings ▸ Updates). It only tells you; it never downloads or installs
anything by itself.

## What it does

- Opens, edits and saves G2 patches (`.pch2`) and performances (`.prf2`).
- Edits the patch on the G2 live over USB: modules, cables, knobs, names and
  colors.
- Four slots and performances, variations, morphs, parameter pages and the
  global knobs.
- Several G2s at once, each in its own window if you like.
- Module library with previews and short descriptions, cable chains, keyboard
  shortcuts you can change.
- Sequence Editor for all the step sequencers of a patch, with melodies, chords,
  rhythms and whole loops.
- Patch Mutator and Patch Adjuster for exploring new sounds.
- Classic, Old School and two dark looks, with your own colors.
- Spectrum and X-Y plot from your audio interface inputs.
- Backup of the G2's memory banks to your Mac.
- On-screen keyboard to play the selected slot.

## Feedback and bug reports

Talk to me and other users on the **Cube G2 Discord**: <https://discord.gg/2kUhfYRa2t>.
Post problems in `#bug-reports` and ideas in `#feedback`. You can also
[open an issue](https://github.com/cubeg2/cube-g2-editor/issues/new/choose) here.

Settings ▸ Feedback in the app lists what to include and shows how to save a
USB log.

## Support

Cube G2 Editor is free, and every feature stays free for everyone. If it makes
your G2 sessions better, you can buy me a coffee:
<https://ko-fi.com/cubeg2>.

## Building from source

You need Xcode (Swift 5.9 or later) and libusb from Homebrew:

```bash
brew install libusb
swift build
swift test
swift run G2EditorApp
```

`Tools/build_app.sh` builds `Cube G2 Editor.app` and the DMG into `dist/`.

## License

Original Cube G2 Editor code is licensed under
[`GPL-3.0-or-later`](LICENSE). Third-party components and data remain subject to
their respective licenses and rights. See [`NOTICE.md`](NOTICE.md) for
attribution, trademark and interface-compatibility notes.

This is an unofficial community project. Nord, Nord Modular and Clavia are
trademarks of Clavia DMI AB. Cube G2 Editor is not affiliated with, authorized,
sponsored or endorsed by Clavia DMI AB or Nord Keyboards. It is provided without
warranty; use it at your own risk.
