# Rust Note

<img src="app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" alt="Rust Note logo" width="144">

Rust Note is a free, offline handwriting notebook for Android tablets and iPad. The library organizes multi-page notebooks and infinite canvases in local folders with search and sorting. The editor previews pen and highlighter strokes immediately and saves each completed stroke through Rust. The app supports English and Hebrew with right-to-left navigation.

## Run the app

From the project root, after installing the tools listed in [CONTRIBUTING.md](CONTRIBUTING.md):

```sh
cd app
flutter pub get --enforce-lockfile
flutter devices
flutter run -d <device-id>
```

Create a notebook in the library and open it to write with an S Pen or Apple Pencil. Draw a line, rectangle, square, triangle, circle, or ellipse in one stroke with **Pen**. Hold the tip still on the screen for half a second to straighten the outline automatically. Use the same hold with **Highlighter** to straighten a line. Once the correction appears, it stays fixed even if the tip moves as you lift. Use Undo or the eraser to remove it.

Tap the selected tool again to open its options below the toolbar divider. Swipe horizontally through saved colors. The **+** button and width controls stay in place. Tap the selected width again or long-press any width to open its slider. Release to save and tap outside to dismiss. The eraser ring follows the tip and shows the sweep diameter at the current zoom. **Whole** hides touched ink immediately. **Partial** opens a gap as you drag. Lift to finish the sweep and use Undo to restore it in one step. Tap **+** beside the colors or tap the selected color again. Swipe through palettes, use the color wheel to mix a color, or choose the eyedropper and tap the page. In the custom picker, drag along the rainbow to select a hue and move the circle to adjust saturation and brightness, or enter a six-digit hex color. Tap the checkmark to save or the back arrow to return to the palettes. Long-press a saved color to delete it. Each tool keeps its own presets across notebooks on this device.

Tap the dashed square **Lasso** icon again to choose **Box** or **Free**. Freehand selection is the default. Drag diagonally to select a rectangle. Laser trails fade together three seconds after your last stroke. Choose **No Tail** for a dot that disappears on lift.

Turn on **Infinite canvas** in **New notebook** to start in the middle of a 32,768 × 32,768 drawing area. Pan in any direction and pinch to zoom up to 8×. Pan limits expand as you write. Zooming out stops at 50% unless the drawing needs more room to fit. Tap **Fit drawing** to bring your marks back into view. Reopening also fits the drawing. In **Share**, PDF, JPG and PNG crop around the drawing with a small margin.

In both modes, pinching pauses at **100%** and a small badge fades in and out. Android tablets with a vibration motor and touch feedback enabled also give a short pulse. On [iPad](https://developer.apple.com/documentation/corehaptics/preparing-your-app-to-play-haptics), the pause and badge provide feedback. This is the opening edge-to-edge view for pages and 1× for the canvas. Keep pinching to move past the stop.

In continuous notebooks, scroll vertically between pages or jump to one from **Pages**. Hold a thumbnail and drag it to reorder pages. Its three-dot menu lets you insert a blank page or duplicate immediately after it, set a template just for that page, clear its content, or delete it. Clear supports Undo. Delete is permanent and unavailable on the last page. The main **Paper template** button sets the paper for all existing and future pages, replacing individual choices. The toolbar's **Add page** appends a sheet below the existing pages. Choose **Text** and tap the paper to type. Use **+** in the writing toolbar to take a picture or choose one from the gallery. The photo appears in the center of the visible page. Tap a photo or text box with a finger to select it while keeping your current tool active. Drag to move it, or use the lasso handles to resize or rotate it. Double-tap a selection for **Copy**, **Cut**, or **Delete**, and tap blank paper to dismiss it. Use the selection menu to remove photos and text. The eraser only affects ink and shapes.

To start a new notebook from a PDF or PowerPoint presentation, choose **Rust Note** from the file’s **Open with** menu. On Android you can also share a single PDF or PPTX to Rust Note. Each import creates a separate notebook named after the file. The original file stays unchanged.

Rust Note creates one image per PDF page or PowerPoint slide and opens the first page. You can write over the images, move them and erase your ink. The images are static, so slide animations and searchable source text do not carry over. Complex slides and missing fonts may look different. Files can be up to 64 MiB and the resulting notebook can contain up to 256 pages.

Open **Share** to export all pages as a PDF by default. Tap **Page range** to select thumbnails, then go back to the format choices. The selection applies to every format and follows notebook order. **JPG** and **PNG** share separate images together. **Note** creates one editable `.rustnote` file with the selected pages and their edit history. Open it with **Restore backup** in Rust Note.

Enable **Draw with finger** in Settings for touch input and use two fingers to navigate while it is enabled. To check persistence, return to the library after writing, then relaunch and reopen the notebook. See the [emulator and simulator checks](CONTRIBUTING.md#required-emulator-and-simulator-checks) and [optional physical tablet checklists](CONTRIBUTING.md#optional-galaxy-tab-s9-checks).

For installable physical-device packages, run `./scripts/build-device.sh android` for the Galaxy Tab S9 or `./scripts/build-device.sh ios` after setting up iPad signing. See [test packages for real devices](CONTRIBUTING.md#test-packages-for-real-devices).

## Project notes

- [Architecture and technical risks](docs/architecture.md)
- [Local notebook format](docs/file-format.md)
- [Two-phase roadmap](docs/roadmap.md)
- [Contributing and development setup](CONTRIBUTING.md)
- [MIT License](LICENSE)

Rust Note uses the operating system's app sandbox. The app has no network services or accounts. Operating system backups follow device settings.
