<p align="center">
  <a href="https://macloving.app/apps/fontwell"><img src="docs/icon.png" width="128" height="128" alt="Fontwell app icon"></a>
</p>

<h1 align="center">Fontwell for Mac</h1>

<p align="center"><strong>Every font, ready when needed.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/fontwell"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/fontwell">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Find the right font quickly and switch on only what today's work needs, with nothing installed for good.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Fontwell is a font manager for designers, editors and anyone with more fonts than their font menus can hold. It brings together the fonts already on your Mac, portable Fontwell libraries, folders you pick, Google Fonts and the fonts Adobe Creative Cloud has synced, so you can browse them in one window, try them in your own text and look through their glyphs and OpenType features.

Fonts are switched on for your other apps without being copied into your system. Your original files are never moved, and the fonts that come with macOS are left alone.

Use it to:

- Narrow a big collection down to the typeface you're after
- Keep your apps' font menus short
- Open a document someone sent you without hunting for its fonts
- Share a set of fonts with colleagues through a folder you already sync

## Features

- **Flexible activation:** Keep a font on across restarts, or turn it on just until you quit Fontwell.
- **Missing font checks:** Check a saved Word, PowerPoint, Excel, InDesign, Sketch, PDF, SVG or web file for fonts it needs.
- **Auto-activation:** Switch to a design app you've enabled and Fontwell can find and turn on its missing fonts.
- **App Sets:** Give an app its own fonts, on while it runs and off when it quits.
- **Apply Font:** Set the font of your current selection in another app from inside Fontwell.
- **Smart filters:** Save searches by weight, width, script, license, designer and more.
- **Portable libraries:** Keep fonts in a library that syncs through Dropbox, iCloud Drive or a network share.
- **Icon fonts:** Search symbol fonts by name and drag glyphs into a design app as SVG or PDF.

## Install

1. [Download Fontwell](https://macloving.app/download/fontwell) from macloving.app.
2. Open the disk image and drag Fontwell to Applications.
3. Open it. Fontwell checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon

### Permissions

| Permission | Why |
| --- | --- |
| Automation | Only for the design apps you turn on, to see which fonts the open document uses and to apply a font to your selection. |
| Login Items | Only if you turn on Open Fontwell at Login, so App Sets and auto-activation work from the moment you log in. |

## Privacy

- **Network:** Google Fonts when you sync the catalog, download a family or scroll past previews (previews can be turned off; a weekly catalog refresh is opt-in). GitHub and jsDelivr only when you download an icon collection. It also contacts macloving.app to check for updates, and Macloving's file storage when it downloads one.
- **Your data:** The font index, tags, sets, smart filters and downloaded fonts stay in your Library folder, and libraries stay wherever you save them. Fontwell reads fonts only from folders and libraries you pick, the system font locations and Creative Cloud's synced folder. There's no account, analytics or tracking, and nothing about your fonts or documents is sent anywhere.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Can Fontwell turn Adobe fonts on and off?

No. You can preview, search and tag them in Fontwell, but Creative Cloud decides when they're on. Fontwell never signs in to Adobe.

### Does it work with Figma?

Yes, through a small plug-in that comes with the app. You import it once into the Figma desktop app as a development plug-in, and it hands the names of missing fonts to Fontwell without editing your file.

### Which apps can't it check?

Affinity, After Effects and Animate can't be checked from outside the app. Keynote, Pages and Numbers show their own missing-font warning, though Apply Font still works in them.

### Can I move over from Suitcase Fusion?

Mostly. The Migration Assistant imports the font files it finds in a folder or a Suitcase vault and turns the folder structure into sets. Tags and other details in Suitcase's own database aren't read.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/Fontwell.git
cd Fontwell
open Fontwell.xcodeproj
```

Pick the **Fontwell** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/Fontwell/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [ColorStill](https://github.com/maclovingapp-org/ColorStill): Pick, tune and keep colors from anywhere on your screen.
- [IconSpace](https://macloving.app/apps/iconspace): Design app icons as editable layers with lit materials, then export everything Xcode needs.
- [Lumera](https://github.com/maclovingapp-org/Lumera): A layered image editor for photos, painting and design, with every edit kept changeable.
- [Prismatica](https://github.com/maclovingapp-org/Prismatica): A color-palette studio for your Mac.

See [all apps](https://macloving.app/apps).

## License

Fontwell is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Fontwell names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
