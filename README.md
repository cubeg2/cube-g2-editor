# Cube G2 Editor

A modern, free and open-source patch editor for the **Clavia Nord Modular G2**,
made for macOS on Apple silicon.

Cube G2 Editor keeps the familiar layout and workflow of the original G2 editor,
so patches look and behave the way G2 players know them, and runs natively on
current Macs.

> **Public beta 0.1.12.** It is developed and tested on a real G2, but it is still
> beta software that sends patches to your synth. **Back up your banks first**
> (Synth ▸ Download Banks from G2…).
>
> This is an early beta. Please try everything you do with your G2 and
> report what doesn't work, looks wrong or feels awkward — see
> [Feedback and bug reports](#feedback-and-bug-reports).

## New version on the way: January 1 at the latest

Want it sooner? Fill in a short survey (about 2 minutes). Once 20 people have answered, I'll release it within two days.

**[Fill in the survey](https://docs.google.com/forms/d/e/1FAIpQLSeoSqP36jOIYzCsFLuSn4FeuDXhBNf7V5pTh8YGOJLwOELDuQ/viewform)**

What's new:

- Work with several G2s at once: choose the one you edit in the top bar, or give each its own window. Copy modules between them, and send a patch or a whole performance from one G2 to another. Do you have two G2s? Please try it and tell me how it works.
- New Perf button next to slots A–D: it switches the G2 between Patch and Performance mode, and the editor shows the four patches of that mode.
- A separate Patch Mutator in every slot, as in the original editor.
- Automatic knob assignment: Auto Assign, Fill Free Pages and the new Assign Wizard.
- Right-click on switches and selector screens shows the list of values together with the rest of the menu.
- The editor can offer to save your patch in the G2 when you quit (Settings ▸ General, off by default).
- Loading a patch into a slot treats the keyboard as the original editor does, with an option in Settings.
- Undo (⌘Z) now also works from floating panels and for the patch name, and gives back the Patch or Performance mode of the G2.
- Select several knob assignments in Parameter Overview and clear them at once.
- Performance: the slot you select on the Nord is now shown in the editor.
- Morphs: more reliable copying and clearing, and no Morph Assign where the original editor has none.
- Overlapping modules are moved apart when a patch is opened.
- The slot bar fits better on smaller screens, and View ▸ Octave Buttons shows or hides the Oct buttons.

## Download

**[Download the latest release](https://github.com/cubeg2/cube-g2-editor/releases/latest)**
(`Cube-G2-Editor-<version>-beta.dmg`)

📄 **Shortcuts & Tricks:** a free four-page PDF with keyboard shortcuts and tips.
[Join the Cube G2 Discord](https://discord.gg/2kUhfYRa2t) to download it.

What changed in each version: [release notes](Sources/G2EditorApp/Resources/ReleaseNotes.md)
(also in the app, under Settings ▸ Updates).

Requirements:

- macOS 15 Sequoia or later
- A Mac with Apple silicon (M1 or newer). Intel Macs are not supported.
- Nord Modular G2 with OS 1.62, connected over USB. The G2X and G2 Engine have
  not been tested yet.

## Installing

1. Open the `.dmg` file and drag **Cube G2 Editor** to **Applications**.
2. Open the app. macOS says it can't check the app for malware. Click **Done**.
3. Open **System Settings ▸ Privacy & Security**, scroll down and click
   **Open Anyway**.

You only need to do this once for every new version. Your settings and patches
stay when you update.

*Why?* Cube G2 Editor is an independent app that isn't registered with Apple, so
macOS can't verify it automatically. This is common for free, independent
software.

The editor checks GitHub for new versions once a day (Settings ▸ Updates). It
only tells you; it never downloads or installs anything by itself.

## What it does

- Opens, edits and saves G2 patches (`.pch2`) and performances (`.prf2`).
- Edits the patch on the G2 live over USB: modules, cables, knobs, names and
  colors.
- Four slots and performances, variations, morphs, parameter pages and the
  global knobs.
- Module library with previews, cable chains, keyboard shortcuts you can change.
- Patch Mutator and Patch Adjuster for exploring new sounds.
- Spectrum and X-Y plot from your audio interface inputs.
- Backup of the G2's memory banks to your Mac.
- On-screen keyboard to play the selected slot.

## Feedback and bug reports

The beta lives on the **Cube G2 Discord**: <https://discord.gg/2kUhfYRa2t>.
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
