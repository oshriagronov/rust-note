# Rust Note

<img src="app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" alt="Rust Note logo" width="96">

Rust Note is a free, open-source handwriting notebook for Android tablets and iPad. Use an S Pen, Apple Pencil, or your finger to take notes, sketch on an infinite canvas, or annotate a PDF. Your notebooks are saved on your device and available offline.

## Guides

### iPad

Both options work with a free Apple Account on iPadOS 15 or later.

- [Install with Sideloadly](docs/install-sideloadly.md) using a Mac or Windows PC. With AutoRefresh and Wi-Fi sync enabled, Sideloadly can automatically renew Rust Note while your computer is awake and on the same Wi-Fi network as your iPad.
- [Install with SideStore](docs/install-ipad.md) to refresh Rust Note directly on your iPad using WireGuard. You can also install updates from SideStore.

### Android tablet

Download the signed APK from [GitHub Releases](https://github.com/oshriagronov/rust-note/releases) and follow the [Android installation steps](CONTRIBUTING.md#install-release-packages).

### Development

- [Set up the development tools](CONTRIBUTING.md#toolchain)
- [Build Android and iPad test packages](CONTRIBUTING.md#test-packages-for-real-devices)
- [Set up Xcode Personal Team signing for iPad](CONTRIBUTING.md#set-up-ipad-signing-once)
- [Run checks and verify builds](CONTRIBUTING.md#checks-and-builds)
- [Build and sign a release](CONTRIBUTING.md#release-packages)

## Benchmarks

On a Galaxy Tab S9 running Android 17, Rust Note reached first display in **220 ms** and used **36% less resident RAM** than Notability while idle on the same PDF.

| App | Cold start to first display | Idle RAM (PSS) | Idle CPU (% of one core) |
| --- | ---: | ---: | ---: |
| Rust Note 0.15.1 | 220 ms | 295.93 MiB | 0.00% observed |
| Notability 1.16.1 | 803 ms | 464.30 MiB | 5.87% |
| Goodnotes 2.0.16 via Samsung Internet | 496.5 ms | Shared with browser | Shared with browser |

Cold-start figures are medians of 20 trials per app and measure when Android first displays the app activity. Idle figures are medians of three 15-second samples with page 1 of the same eight-page PDF open. PSS counts each process's share of resident memory. Goodnotes' timing measures the browser activity, and its own resource use could not be isolated from the browser.

[Full results, raw data, and reproduction instructions](docs/benchmarks/galaxy-tab-s9-session/README.md)

## Questions and answers

### Is Rust Note free?

Yes. Rust Note will always be free to use.

### What can I do with Rust Note?

Create notebooks with multiple pages or an infinite canvas, organize them in folders, and add handwriting, shapes, typed text, or photos. Import PDF and PowerPoint files to annotate, or share your work as PDF, JPG, or PNG. The interface supports English and Hebrew, including right-to-left navigation.

### Do I need a Rust Note account?

Rust Note works offline and requires no account. To move or back up an editable notebook, choose **Note** in the Share menu to create a `.rustnote` file, then use **Restore backup** in Rust Note to open it.

### What information does Rust Note store or share?

The [Privacy Policy](PRIVACY.md) explains local storage, deletion, backups and optional update checks. The [Terms of Use](TERMS.md) cover your content and rights under the MIT License.

### What's being worked on?

See the [roadmap by work group](docs/roadmap.md) for current priorities, planned work, and verification results.

### How can I contribute?

Start with the [development guide](CONTRIBUTING.md). The [architecture](docs/architecture.md) and [notebook format](docs/file-format.md) describe how the app works. Rust Note is released under the [MIT License](LICENSE).

Built for students, by students. ❤️
