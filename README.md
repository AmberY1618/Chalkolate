<p align="center"><img src="Resources/Chalkolate.png" width="108" alt="Chalkolate app icon"></p>

# Chalkolate

**Write on a PDF as you teach. Keep an editable copy and send students a finished handout.**

Chalkolate is a free, open-source PDF annotation app for macOS. Bring a pen tablet, a mouse or a trackpad. You can teach offline without an account.

[简体中文](README.zh-CN.md) · [Releases](https://github.com/AmberY1618/Chalkolate/releases) · [Installation](#install-the-072-beta) · [Changelog](CHANGELOG.md) · [Privacy](PRIVACY.md)

![A philosophy handout open in Chalkolate with page thumbnails and annotation tools](Screenshots/01-overview.png)

## Mark up a worksheet

Press **T** to type a note next to a question. The box grows as you type until you set its width. Switch to **H** to highlight the phrase you want students to notice.

![A typed note and a yellow highlight above practice exercises](Screenshots/02-text&highlighting.png)

## Work through a problem by hand

Press **P** to write directly on the page. The pen and highlighter remember separate widths, so you can switch from a broad highlight to a fine handwritten note.

![Red handwriting above a multiple-choice exercise](Screenshots/03-handwriting.png)

## Build a diagram as you explain

Press **G** to draw lines, arrows, rectangles or ellipses. Hold **Shift** for a circle, a square or a line snapped to 45° steps. Press **S** to move the parts as the discussion changes.

![A ball on an inclined plane with a blue arrow](Screenshots/04-shapes.png)

## Paste a picture and crop it in place

Copy a screenshot or an image, then press **⌘V** outside a text box. You can also drag an image file onto the page. Drag a corner to resize or double-click to crop.

![A cat photo selected on the worksheet with resize handles](Screenshots/05-images&crop.png)

## Teach in your language

Choose **Chalkolate → Language** and restart the app. Follow the system setting or choose English, 简体中文, 日本語, 한국어, Español, Français or Русский.

![The language menu with seven interface languages](Screenshots/06-languages.png)

## Make room for the next step

When a derivation runs past the margin, press **⇧⌘N** to insert a blank page of the same size immediately after the question. For a fresh board, press **⌘N** and choose blank, ruled or grid paper.

After class, save a **Teacher** copy so you can revise your notes. Select the pages you covered in the sidebar and press **⇧⌘E** to export a **Student** PDF with the annotations flattened onto the page. You can also export the current page, a range or the whole document.

## Install the 0.7.2 beta

One universal download targets Intel and Apple Silicon Macs running macOS 13 or later. Automated tests ran on Apple Silicon with macOS 26. Intel hardware and Ventura still need field testing.

1. In Releases, download the DMG and its matching SHA-256 file. GitHub’s source archives are for building from source.
2. From the download folder, run `shasum -a 256 -c Chalkolate-0.7.2.dmg.sha256`. Check for `OK`.
3. Open the DMG, drag **Chalkolate** into **Applications**, eject the disk image and launch the app from Applications.

The beta is ad hoc signed and has no Apple notarization. macOS may block the first launch. Verify the source and checksum before following [Apple’s guidance](https://support.apple.com/en-us/102445). Stop if macOS reports malware or a damaged download.

**Upgrading from Chalk?** Save important work and quit the old version first. Both apps share local preferences and drafts. Existing whiteboards stay in their original folder. New boards go to Documents/Chalkolate Whiteboards.

## Keyboard shortcuts and gestures

The title bar and sidebar show the current page and total, for example **6 / 24**. Click the sidebar counter to jump. A checkmark counts selected thumbnails separately. Drag the divider between the thumbnails and the PDF to resize the sidebar. The thumbnails scale with it.

| Task | Shortcut or gesture |
| --- | --- |
| Open a worksheet or start a board | ⌘O or ⌘N |
| Pan or select | V or S. Drag a box to include anything it touches. Shift adds, ⌘ toggles. |
| Write and highlight | P or H. Each remembers its own width during the session. |
| Annotate a diagram | G for lines, arrows, rectangles and ellipses. Hold Shift for 45° increments, squares or circles. |
| Add a note | T. The text box grows as you type. Resize to fix its width. |
| Add a screenshot | ⌘V outside a text editor. Drag corners to scale, ⌘K to crop. |
| Erase | E removes whole strokes or shapes first, then text boxes. Images stay until selected and deleted. |
| Insert a page or jump by number | ⇧⌘N or ⌘J |
| Organize pages | Shift or ⌘ select thumbnails. Drag to reorder, right-click to duplicate, Delete to remove. ⌘Z undoes the batch. |
| Save editable work | ⌘S offers Save As or explicit overwrite. ⇧⌘S saves a teacher copy. |
| Share a handout | ⇧⌘E exports all, current, selected or a range of pages. Choose Student for flattened marks or Teacher for future edits. |

## FAQ

**Will it change my original?** Editing keeps a local draft. Saving over the original requires an explicit choice. Keep a teacher copy before sharing flattened work. Drafts are checked roughly every 30 seconds and may be deferred while drawing.

**Can I work offline?** Yes. No account is needed. The optional daily GitHub check is on by default. Disable it under Chalkolate → Check Automatically Each Day. The app menu shows available stable releases. Choose Check for Updates to check manually. You decide when to download and replace the app.

**What should I test?** Tablet pressure, large scanned PDFs and rotated pages are especially useful beta cases. Report your macOS version, chip, input device and steps to reproduce. Remove student data before sharing examples.

## Build from source

Use a Mac with a recent Swift toolchain and macOS SDK supporting both architectures. The release build uses the Makefile, Swift, AppKit, PDFKit and Core Graphics.

```sh
make app
make test
make dmg
```

The app and release files appear in `dist/`. Tests run on the host architecture and use the sample PDFs in `Examples/`. Keep personal files outside `build/` and `dist/`.

## Credits

Maintained by **AmberY1618**. Based on [PDFInk by btarun13](https://github.com/btarun13/PDFInk). Distributed under the [MIT license](LICENSE).
