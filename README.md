<p align="center">
  <img src="./app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="80" height="80" alt="Rust Note logo">
</p>

<h1 align="center">Rust Note</h1>

<p align="center">A free, open-source handwriting notebook for Android tablets and iPad.</p>

<p align="center">
  <a href="https://github.com/oshriagronov/rust-note/releases/latest"><strong>Download</strong></a> ·
  <a href="#android">Android</a> ·
  <a href="#ipad">iPad</a> ·
  <a href="./docs/roadmap.md">Roadmap</a> ·
  <a href="./CONTRIBUTING.md">Contribute</a>
</p>

<p align="center">
  <img src="./.github/readme/editor.webp" width="100%" alt="A Rust Note page with handwritten astronomy notes and a color drawing of the solar system on grid paper">
</p>

Write with an S Pen, Apple Pencil, or your finger. Rust Note saves your notebooks on your device, so you can keep writing offline without an account.

## Features

- **Pages or an infinite canvas.** Take lecture notes on lined or grid paper, or sketch a mind map with room to expand in every direction.
- **Handwriting and sketches.** Switch between pen, fountain pen, pencil, and highlighter. Hold at the end of a stroke to straighten a line or tidy up a shape.
- **Document annotation.** Import a PDF or PowerPoint presentation (`.pptx`) and write directly on each page or slide.
- **Mixed media.** Add photos and typed text alongside your handwriting. Use the lasso to move them together.
- **Notebook library.** Organize notebooks in folders, mark favorites, and search by title. Switch between English and Hebrew, including right-to-left navigation in Hebrew.
- **Sharing and backups.** Share pages as PDF, JPG, or PNG. Choose **Share → Note** to send an editable `.note` file. On Android or iPad, tap **+ → Import** in the library to open a PDF, PPTX or editable `.note` file. Use **Settings → Backup and restore** to save or restore the whole library in one `.rustnote` file.

## Install

Download the file for your tablet under **Assets** in the [latest release](https://github.com/oshriagronov/rust-note/releases/latest).

### Android

Open the signed **APK** on an ARM64 Android tablet. If prompted, allow **Install unknown apps** for the browser or file manager you used to open it. [Android installation guide](CONTRIBUTING.md#install-release-packages)

### iPad

Install the **IPA** on iPadOS 15 or later with a free Apple Account. The signature expires every seven days. Choose how you want to renew it.

- [Sideloadly](docs/install-sideloadly.md) can renew the signature automatically over Wi-Fi when your Mac or Windows PC is awake and on the same network as your iPad. Enable AutoRefresh and Wi-Fi sync during setup.
- [SideStore](docs/install-ipad.md) lets you refresh Rust Note and install updates directly on your iPad after initial setup. The guide covers WireGuard configuration.

## Benchmarks

On a Galaxy Tab S9 running Android 17, Rust Note 0.15.1 reached first display in **220 ms** and used **36% less resident RAM** than Notability while idle on the same PDF.

| App | Cold start to first display | Idle RAM (PSS) | Idle CPU (% of one core) |
| --- | ---: | ---: | ---: |
| Rust Note 0.15.1 | 220 ms | 295.93 MiB | 0.00% |
| Notability 1.16.1 | 803 ms | 464.30 MiB | 5.87% |
| Goodnotes 2.0.16 via Samsung Internet | 496.5 ms | — | — |

Goodnotes opened in Samsung Internet. Its launch time measures the browser’s first display, so we could only measure memory and CPU use for the browser as a whole.

<details>
<summary>How we measured startup, memory, and CPU</summary>

We measured the time from a cold start to Android’s first display of the app and took the median of 20 trials per app.

With page 1 of the same eight-page PDF open, we took three 15-second samples per app and reported the median. Proportional set size (PSS) counts each app’s share of resident memory. Rust Note’s median CPU use rounded to zero at the available precision.

[Full results, raw data, and reproduction instructions](docs/benchmarks/galaxy-tab-s9-session/README.md)

</details>

## Contributing

Rust Note uses Flutter for the tablet interface and Rust for notebook editing and storage. The [development guide](CONTRIBUTING.md) covers setup, builds, and testing.

- [Architecture](docs/architecture.md) · [Notebook format](docs/file-format.md) · [Roadmap](docs/roadmap.md)
- [Test packages](CONTRIBUTING.md#test-packages-for-real-devices) · [iPad signing](CONTRIBUTING.md#set-up-ipad-signing-once) · [Release packages](CONTRIBUTING.md#release-packages)

---

<p align="center">Built for students, by students. ❤️</p>

<p align="center">
  <a href="./LICENSE">MIT License</a> ·
  <a href="./PRIVACY.md">Privacy Policy</a> ·
  <a href="./TERMS.md">Terms of Use</a>
</p>
