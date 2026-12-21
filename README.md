# Rust Note

<img src="app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" alt="Rust Note logo" width="96">

Rust Note is a free, open-source handwriting notebook for Android tablets and iPad. Use an S Pen, Apple Pencil, or your finger to take notes, sketch on an infinite canvas, or annotate a PDF. Your notebooks are saved on your device and available offline.

## How do I install it?

Check [GitHub Releases](https://github.com/oshriagronov/rust-note/releases) for a signed ARM64 Android APK and an unsigned iPad IPA. Sign and provision the IPA before installing it. See [release installation](CONTRIBUTING.md#install-release-packages) for both packages.

To build from source, clone or download this repository and follow the [toolchain setup](CONTRIBUTING.md#toolchain) for your platform.

### Android tablet

Enable USB debugging on your tablet and connect it to your computer. From the repository root, build the APK and install it with ADB.

```sh
./scripts/build-device.sh android
adb install -r dist/device-tests/rust-note-android-arm64.apk
```

### iPad

Use [Rust Note’s SideStore source](https://github.com/oshriagronov/rust-note/releases/latest/download/sidestore.json) to install and update with a free Apple Account. Follow the [SideStore setup and update steps](CONTRIBUTING.md#install-and-update-with-sidestore).

For a source build, follow the [Xcode Personal Team signing setup](CONTRIBUTING.md#set-up-ipad-signing-once) and run the app from Flutter with your iPad connected.

## Questions and answers

### What can I do with Rust Note?

Create notebooks with multiple pages or an infinite canvas, organize them in folders, and add handwriting, shapes, typed text, or photos. Import PDF and PowerPoint files to annotate, or share your work as PDF, JPG, or PNG. The interface supports English and Hebrew, including right-to-left navigation.

### Do I need a Rust Note account?

Rust Note works offline and requires no account. To move or back up an editable notebook, choose **Note** in the Share menu to create a `.rustnote` file, then use **Restore backup** in Rust Note to open it.

### What's being worked on?

See the [roadmap by work group](docs/roadmap.md) for current priorities, planned work, and verification results.

### How can I contribute?

Start with the [development guide](CONTRIBUTING.md). The [architecture](docs/architecture.md) and [notebook format](docs/file-format.md) describe how the app works. Rust Note is released under the [MIT License](LICENSE).
