# Rust Note

<img src="app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" alt="Rust Note logo" width="96">

Rust Note is a free, open-source handwriting notebook for Android tablets and iPad. Use an S Pen, Apple Pencil, or your finger to take notes, sketch on an infinite canvas, or annotate a PDF. Your notebooks are saved on your device and available offline.

## Guides

### iPad

Start with the [illustrated iPad installation guide](docs/install-ipad.md) to install and update Rust Note with a free Apple Account.

- Install SideStore on [Mac](docs/install-ipad.md#on-a-mac), [Windows](docs/install-ipad.md#on-windows), or [Linux](docs/install-ipad.md#on-linux)
- [Add the Rust Note source and install](docs/install-ipad.md#4-add-rust-note-and-install-it)
- [Update and refresh Rust Note](docs/install-ipad.md#keep-rust-note-working)
- [Official SideStore installation guide](https://docs.sidestore.io/docs/installation/install)

### Android tablet

Download the signed APK from [GitHub Releases](https://github.com/oshriagronov/rust-note/releases) and follow the [Android installation steps](CONTRIBUTING.md#install-release-packages).

### Development

- [Set up the development tools](CONTRIBUTING.md#toolchain)
- [Build Android and iPad test packages](CONTRIBUTING.md#test-packages-for-real-devices)
- [Set up Xcode Personal Team signing for iPad](CONTRIBUTING.md#set-up-ipad-signing-once)
- [Run checks and verify builds](CONTRIBUTING.md#checks-and-builds)
- [Build and sign a release](CONTRIBUTING.md#release-packages)

## Questions and answers

### Is Rust Note free?

Yes. Rust Note will always be free to use.

### What can I do with Rust Note?

Create notebooks with multiple pages or an infinite canvas, organize them in folders, and add handwriting, shapes, typed text, or photos. Import PDF and PowerPoint files to annotate, or share your work as PDF, JPG, or PNG. The interface supports English and Hebrew, including right-to-left navigation.

### Do I need a Rust Note account?

Rust Note works offline and requires no account. To move or back up an editable notebook, choose **Note** in the Share menu to create a `.rustnote` file, then use **Restore backup** in Rust Note to open it.

### What's being worked on?

See the [roadmap by work group](docs/roadmap.md) for current priorities, planned work, and verification results.

### How can I contribute?

Start with the [development guide](CONTRIBUTING.md). The [architecture](docs/architecture.md) and [notebook format](docs/file-format.md) describe how the app works. Rust Note is released under the [MIT License](LICENSE).

Built for students, by students. ❤️
