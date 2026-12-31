# Development

## Feature workflow

Choose one feature from the [roadmap](docs/roadmap.md). Before starting, pull the latest changes into `main` and check local and remote branches for an existing branch for that feature. Continue on the existing branch if one exists; otherwise, create a branch from the updated `main` named exactly after the roadmap ID, such as `RN-103`, and push it immediately so others can see the work is underway. Use a different branch for each feature.

Commit and push feature work as it progresses. Use quick host checks as needed, such as formatting, static analysis, or a focused unit or widget test. For documentation-only changes, use `git diff --check`.

Once development is finished and the feature is ready to merge, pull the latest `main` changes into the feature branch and resolve conflicts without losing existing functionality. Then run the applicable roadmap acceptance checks and regressions for affected features already on `main`. Reserve full test suites, benchmarks, device builds, and Android emulator and iPad simulator runs for this pre-merge stage.

When acceptance checks pass, commit the roadmap completion update with any final feature changes and push the feature branch. Merge into `main` and push `main` only after verification passes and the user approves the feature as done.

Bump the app version in `app/pubspec.yaml` only when app changes are merged into `main` or committed directly to `main`. Choose the major, minor, or patch increment according to the changes, and increment the build number after `+` for each bump. Include the bump in the merge or direct commit, not in feature-branch commits. Documentation-only, Markdown-only, and other changes that do not affect the app do not need a version bump.

## Toolchain

- Flutter **3.50.2** with Dart 3.14. Set its `bin` directory on your PATH. This checkout was set up with the SDK at `~/develop/flutter` on macOS.
- Rust via rustup. The Flutter native build uses the exact toolchain in `rust/crates/bridge/rust-toolchain.toml`. Use that same toolchain for workspace checks.
- Android SDK platform 36, NDK 28.2.13676358, platform-tools, and a compatible JDK. Android Studio's bundled JDK 25 and Gradle wrapper 9.5 were available in the development environment. Java 17 is the source compatibility level. Follow Android Studio's SDK Manager for SDK installations and license prompts.
- Apple Silicon Mac with Xcode and iPad simulator runtime for iPad builds. Xcode 27.2 and the iOS 27 simulator runtime are the local setup. An unsigned build for a generic device and a simulator build require no paid Apple account. Install on a personal iPad using a free Personal Team in Xcode. [Flutter iOS setup](https://docs.flutter.dev/platform-integration/ios/setup)

```sh
rustup toolchain install 1.99.1 --profile minimal --component rustfmt --component clippy
rustup target add --toolchain 1.99.1 aarch64-linux-android
# On a Mac doing Apple target development
rustup target add --toolchain 1.99.1 aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios

cd app
flutter doctor -v
flutter pub get --enforce-lockfile
```

## Checks and builds

### Local check runner

Run these commands from the repository root. The runner stops at the first failure and prints the log path. Each run keeps a private temporary directory with one log per step. AI contributors use the summary and inspect only failed checks' logs.

| Command | Coverage |
| --- | --- |
| `./scripts/check.sh quick diff` | Check staged and unstaged changes against HEAD for whitespace errors. |
| `./scripts/check.sh quick` | Rust formatting and Clippy, Dart formatting and Flutter analysis. Append `rust` or `flutter` to select one side. |
| `./scripts/check.sh quick rust restores_multipage_ink` | Run Rust tests matching the filter. |
| `./scripts/check.sh quick flutter test/brush_test.dart` | Run a single test file relative to `app/`. |
| `./scripts/check.sh premerge <android-serial> <ipad-id>` | Run quick checks, workspace and Flutter host suites, then isolated Android and iPad integration tests on booted tablets. Append `--backup` to include both transfer directions in the same run. |
| `./scripts/check.sh backup <android-serial> <ipad-id>` | Run just the Android → iPad → Android profile sequence and verify both transferred restores. |
| `./scripts/check.sh performance ink <android-serial> [ipad-id]` | Run an Android profile benchmark and optionally an iPad debug benchmark. Choose `ink`, `grid`, `document`, or `eraser`. The summary includes up to six measurement lines per device. |

Use the [device checks](#optional-emulator-and-simulator-checks) for interpreting measurements and manual smoke tests. Run change-specific builds, Rust benchmarks and special fixtures separately as applicable.

### Individual commands

Choose the commands relevant to the change and its stage in the [feature workflow](#feature-workflow). Run the Rust commands from the repository root and the Flutter commands from `app/`.

GitHub's Checks workflow skips pushes and pull requests that change only Markdown files or files under `docs/`. Changes that also include code, build configuration, scripts, or workflows still run the checks. Release packaging runs only for version tags and verifies that the tagged commit includes app changes.

```sh
cargo +1.99.1 fmt --manifest-path rust/Cargo.toml --all -- --check
cargo +1.99.1 clippy --locked --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings
cargo +1.99.1 test --locked --manifest-path rust/Cargo.toml --workspace
cargo +1.99.1 bench --locked --manifest-path rust/Cargo.toml -p notebook --bench ink_and_storage
cargo +1.99.1 bench --locked --manifest-path rust/Cargo.toml -p notebook --bench portable_storage
```

```sh
cd app
dart format --output=none --set-exit-if-changed lib hook test integration_test
flutter analyze
flutter test test
flutter build apk --debug --target-platform android-arm64
flutter build ios --simulator --debug --no-codesign
flutter build ios --debug --no-codesign
flutter test integration_test/notebook_test.dart -d <ipad-simulator-id>
```

The workspace and Flutter application each check in a lockfile. The Flutter hook builds the mobile Rust library, and it also builds a host library for Flutter's test runner. When changing bridge signatures, regenerate the bindings with:

```sh
cargo install --locked cargo-expand --version 1.0.129
cargo install --locked flutter_rust_bridge_codegen --version 2.13.0
cd app
flutter_rust_bridge_codegen generate
cd ..
cargo +1.99.1 fmt --manifest-path rust/Cargo.toml --all
```

Pass an empty scratch directory after `--` to keep the portable benchmark's backup of each synthetic notebook. The benchmark prints the executable path.

To measure a notebook filled with 256 pages and 200,000 strokes, run the `stress` benchmark with `-- course`. It reports the time of each operation and, on Linux, peak memory. Set `TMPDIR` to a memory-backed directory to leave out disk latency.

To measure restore separately from fixture generation, run the same release benchmark executable with `restore <scratch-directory>/dense-notebook.rustnote` under `/usr/bin/time -l` on macOS. Each invocation restores to a fresh temporary library and reports elapsed restore time. Compare the maximum resident set size across runs using the same archive.

Before merging storage or PDF changes, run the full-course regression in release mode. It takes a few seconds and checks opening, page memory, undo, PDF export, backup and restore with 256 pages and 200,704 strokes.

```sh
cargo +1.99.1 test --locked --release --manifest-path rust/Cargo.toml -p notebook --lib full_course -- --ignored
```

The disk-full regression fills a disposable filesystem of at most 128 MiB. On macOS, use a small mounted disk image. On Linux, `unshare -rm` followed by `mount -t tmpfs -o size=100m none <directory>` gives a private one without root. Run the test with `RN107_SMALL_VOLUME` set to its mount point.

```sh
cargo +1.99.1 test --locked --manifest-path rust/Cargo.toml -p notebook --test backup full_volume_preserves_ink_history_and_backup_until_retry -- --ignored
```

## Test packages for real devices

Run from the repository root. The script uses Flutter from PATH or the local SDK at `~/develop/flutter`.

```sh
./scripts/build-device.sh android
./scripts/build-device.sh ios
./scripts/build-device.sh
```

The Android command writes `dist/device-tests/rust-note-android-arm64.apk`. With release signing configured, it builds a release APK and verifies its certificate. On the project Mac it uses `~/RustNoteSigning/rust-note-release.p12` and the **Rust Note Android release keystore** password in macOS Keychain. On other setups, supply the five [Android signing settings](#configure-android-release-signing) as environment variables.

With no release key available, the command builds a profile APK signed with the local debug key. Use a release-signed build with the same or a newer app build to update a copy installed from GitHub. Enable USB debugging before installing. If multiple devices are connected, select the tablet with `adb -s <serial>`.

```sh
adb install -r dist/device-tests/rust-note-android-arm64.apk
```

The iOS command builds `dist/device-tests/rust-note-ipados.ipa` in release mode for standalone use on provisioned iPads. It packages the Xcode-signed application, checks its signature and requires an embedded profile with a test device. The default command builds Android first and reports a failure if the iPad build cannot finish. A package from an earlier run remains available when a build fails, so use the paths reported by the current run.

#### Test apps with filled notebooks

Some problems only show in a very full notebook, such as slow opening, high memory use or limits on erasing and undo. Add `--filled` to build a test app that already contains such notebooks, so anyone can check them on a real device:

```sh
./scripts/build-device.sh android --filled
./scripts/build-device.sh ios --filled
```

The app adds two notebooks on its first launch, which takes longer than usual:

- **Filled course** has 256 numbered pages and 200,704 strokes. Use it for opening, scrolling, writing, erasing, PDF export and backup.
- **Undo 1-120** has 120 numbers added one at a time. Undo until it stops, and 1–20 should remain with the current limit of 100 edits.

The packages are named `dist/device-tests/rust-note-filled-android-arm64.apk` and `rust-note-filled-ipados.ipa`. They use the same app ID and version as the normal app, so back up your library before installing one over an existing copy. Deleted notebooks do not come back.

Default test packages and releases never include these notebooks. The option turns on the `filled-notebooks` Cargo feature through a temporary `app/.filled-notebooks` file, and release packaging fails if that file is left behind. Without a Mac, the iPad command pushes a temporary `filled/<branch>` branch to start the build on GitHub, then deletes it. The notebooks are defined in `rust/crates/notebook/src/library/filled_notebooks.rs`.

#### iPad builds without a Mac

Xcode runs only on macOS, so the [iPad test build](.github/workflows/ios-test-build.yml) workflow builds an unsigned IPA on a GitHub Mac for each push to a branch other than `main`. Pushes that change only documentation are skipped. A newer push cancels the build in progress for that branch.

On Linux, install and sign in to the [GitHub CLI](https://cli.github.com/), push the branch and run `./scripts/build-device.sh ios`. It waits for the build of the pushed commit, replaces `dist/device-tests/rust-note-ipados.ipa` and deletes the copy on GitHub. Deleting requires write access to the repository. Any build left on GitHub expires after a day. Running the command again after the copy is gone rebuilds it. Older branches need the latest `main` merged in first.

Sign and install the IPA with [Sideloadly](docs/install-sideloadly.md) or SideStore. It uses the same app ID as the release, so back up your library before installing it over an existing copy.

### Set up iPad signing once

1. Connect and trust the iPad, enable Developer Mode, and add your Apple Account in Xcode Settings. A free Personal Team can provision an iPad you own. Apple currently limits free provisioning profiles to seven days. [Apple developer account overview](https://developer.apple.com/help/account/basics/about-your-developer-account)
2. On a fresh checkout, run `flutter build ios --debug --config-only --no-codesign` from `app/` to generate the local Xcode settings. Open `app/ios/Runner.xcworkspace` in Xcode. Select **Runner → Signing & Capabilities**, enable automatic signing, and select your team for the Runner target. Set a unique bundle identifier if Xcode reports a conflict. Keep personal signing settings local.
3. From `app/`, run `flutter run -d <ipad-device-id>` once with the iPad connected, using the device ID from `flutter devices`. This lets Xcode provision the connected device. Run the build script from the repository root when signing is ready. [Flutter iOS setup](https://docs.flutter.dev/platform-integration/ios/setup)
4. For command-line installation, extract the IPA and install the signed app from its `Payload` directory. Use the identifier from `xcrun devicectl list devices`.

```sh
ipa_install_dir="$(mktemp -d)"
unzip -q dist/device-tests/rust-note-ipados.ipa -d "$ipa_install_dir"
xcrun devicectl device install app --device <ipad-device-id> "$ipa_install_dir/Payload/Runner.app"
rm -rf "$ipa_install_dir"
```

## Google Play preview

Run these commands from the repository root with the Android toolchain above.

```sh
cd app
flutter pub get --enforce-lockfile
flutter build appbundle --release --target-platform android-arm64 --dart-define=RN_PLAY=true
python3 ../scripts/check-play-bundle.py
```

Pull requests that change the Play workflow, its scripts, Android app packaging or the app updater build an unsigned preview. The manual **Actions → Google Play bundle preview → Run workflow** produces the unsigned `play-preview-unsigned` artifact once the workflow is on the default branch. The preview job uses no signing or publishing credentials. See [Play setup and release checks](docs/google-play.md) for optional tag signing. The existing release workflow continues to distribute the direct APK, IPA and SideStore feed. Omit the Play define for direct APKs.

Before the first upload, confirm the package ID and choose a [Play App Signing](https://developer.android.com/studio/publish/app-signing) key strategy. To support in-place upgrades from GitHub, preserve the installed signing identity and use a higher version code. Keep a separate upload key in a protected environment. Verify the upload certificate and test Play-delivered APKs on the internal track, including [16 KB page support](https://developer.android.com/guide/practices/page-sizes), tablet availability and notebook retention. The preview checks ELF alignment and locally generated split APKs. Confirm Play delivery separately.

## Release packages

After an approved app merge with a version and build bump, push `main` first. Create an annotated tag on the final merge commit and push that tag, for example `v0.12.1` for `version: 0.12.1+16`.

```sh
git tag -a v0.12.1 -m "Rust Note 0.12.1" <final-merge-commit>
git push origin refs/tags/v0.12.1
```

The [release packaging workflow](.github/workflows/release.yml) builds both packages from the tagged commit and prefixes the tag with `rust-note-` for the GitHub release title. For example, tag `v0.12.1` produces the title `rust-note-v0.12.1`. The workflow checks the tag against the first-parent history of `main` and requires an app change and a version and build bump. Push app release tags individually. Documentation and maintenance merges do not create a tag or release.

Under **Actions → Release packages**, check that both build jobs verified the version and build and that Android verified its signing certificate. Open the matching release under **Releases** for the signed APK and unsigned IPA, for example `rust-note-v0.12.1.apk` and `rust-note-v0.12.1.ipa`. The workflow generates `sidestore.json` from the same IPA, uploads all three files to a draft, checks the uploaded digests and then publishes the release. If signing or an upload fails, fix the cause and use **Re-run failed jobs** to reuse successful builds. A matching uploaded asset can be reused. A conflicting or incomplete asset stops publication and requires inspection of the draft. The workflow never clobbers release assets or moves tags.

Publish jobs queue across tags. The highest published stable semantic version is **Latest**, regardless of the order jobs finish; an older draft can publish without replacing the latest version. After verifying uploaded digests, publication confirms that the Latest endpoint names the highest stable version and includes the APK, IPA and SideStore source. Run `python3 scripts/test-publish-release.py -v` to exercise the publisher against local mocked GitHub releases without writing to GitHub. GitHub re-runs use the code from the original tagged commit: legacy tags cut before this safeguard still use the old publisher. Do not re-run a legacy publication job merely to change Latest; instead inspect the release assets and correct the Latest marker for the intended highest published stable tag.

### Configure Android release signing

In the GitHub repository, go to **Settings → Environments** and create `android-release`. Under **Deployment branches and tags**, choose **Selected branches and tags** and add a tag rule for `v*`. Add the values below under **Environment secrets** or **Environment variables**. Keep the signing workflow and `main` under trusted write access, and use repository tag rules to restrict who can create or move release tags. GitHub Actions can use the keystore during an authorized release build. Anyone can download the resulting signed APK. [GitHub guidance on workflow secrets](https://docs.github.com/en/actions/reference/security/secure-use)

| Environment | Setting | Value |
| --- | --- | --- |
| `android-release` | Secret `ANDROID_KEYSTORE_BASE64` | Base64 of the release keystore with its private key |
| `android-release` | Secret `ANDROID_KEYSTORE_PASSWORD` | Keystore password |
| `android-release` | Secret `ANDROID_KEY_ALIAS` | Release key alias |
| `android-release` | Secret `ANDROID_KEY_PASSWORD` | Release key password |
| `android-release` | Variable `ANDROID_CERT_SHA256` | SHA-256 fingerprint of the release key's certificate, available from `keytool -list -v -keystore <file> -alias <alias>` |

If Rust Note has no Android release key yet, create it outside the checkout with `keytool -genkeypair -keystore <private-path>/rust-note-release.p12 -alias rust-note-release -keyalg RSA -keysize 2048 -validity 10000`. For this PKCS#12 keystore, use its password for both password secrets. Use the same key and pinned fingerprint for every Android release so Android accepts in-place updates. Keep a secure backup of the keystore and passwords. [Android app signing](https://developer.android.com/studio/publish/app-signing)

On macOS, use `openssl base64 -A -in <keystore-file> | pbcopy` to copy the encoded keystore and paste it directly into `ANDROID_KEYSTORE_BASE64` in GitHub's secret editor. Keep the signing files and passwords outside the checkout.

### Install release packages

- **Android**. Download the APK from the matching GitHub release and open it on an ARM64 tablet. If Android prompts, allow **Install unknown apps** for the app opening the file. With USB debugging enabled, `adb install -r rust-note-v0.12.1.apk` also works for release `v0.12.1`. An earlier locally signed test package can have a different signing key. Export or back up its notebooks before removing it to install the release APK.
- **iPad**. Sign and install the release IPA with a free Apple Account using [Sideloadly on Mac or Windows](docs/install-sideloadly.md) or [SideStore on iPad](#install-and-update-with-sidestore). For a direct install from source, use the [free Personal Team setup](#set-up-ipad-signing-once).

### Install and update with SideStore

Follow the [official SideStore installation guide](https://docs.sidestore.io/docs/installation/install) to set up SideStore. Then follow the [Rust Note iPad guide](docs/install-ipad.md) to add the source and install the app. SideStore lists available updates in **My Apps**.

The release workflow derives the listing’s app ID, version, build, minimum iPadOS, privacy descriptions, file size and checksum from the IPA. If Rust Note adds custom app entitlements, update the source’s entitlement declarations before publishing that release. The source URL follows the latest published app release.

## Device verification

<a id="required-emulator-and-simulator-checks"></a>

### Optional emulator and simulator checks

Run the applicable host checks before merging. You may skip both simulations, run either suite independently, or use `./scripts/check.sh premerge <android-serial> <ipad-id>` for both. For individual runs, boot the selected device and run the corresponding commands below from the repository root.

```sh
adb devices -l
./scripts/test-android-device.sh <emulator-serial>

cd app
flutter test integration_test/notebook_test.dart -d <ipad-simulator-id>
```

The Android script uses `rsync` and a temporary checkout. It installs **Rust Note Device Tests** as `org.rustnote.rust_note.device_test`, in a sandbox separate from the regular app. The test app stays installed for later reruns. The suite covers simulated stylus drawing, autosave, reopening, the v1 migration, continuous page scrolling, mixed Hebrew and English text, embedded images, nested folders, title search, sorting, saved preferences, Hebrew RTL, page-relative ink after pinch and pan, and exporting and restoring a portable backup beside a damaged original. Use the system file dialogs for native backup and image import smoke tests. [Flutter integration testing](https://docs.flutter.dev/cookbook/testing/integration/introduction)

The portable backup test prints a synthetic two-page backup as a base64 `RN204_FIXTURE` line. With no input it restores its own export. To verify a transfer in both directions, run the Android debug suite first, pass its fixture to the iPad simulator, then pass the iPad fixture to the isolated Android profile run. Use only the synthetic test data. Check for `RN204_RESTORED transferred` and a passing suite on both receivers.

```sh
./scripts/test-android-device.sh <emulator-serial> | tee /tmp/rust-note-android.log
android_fixture=$(awk '/^RN204_FIXTURE / { print $2 }' /tmp/rust-note-android.log)
test -n "$android_fixture" && (cd app && flutter test integration_test/notebook_test.dart -d <ipad-simulator-id> --dart-define="RN204_FIXTURE=$android_fixture") | tee /tmp/rust-note-ipad.log
ipad_fixture=$(awk '/^RN204_FIXTURE / { print $2 }' /tmp/rust-note-ipad.log)
test -n "$ipad_fixture" && RN_ANDROID_PROFILE=1 RN204_FIXTURE="$ipad_fixture" ./scripts/test-android-device.sh <emulator-serial>
```

The dense-page test prints one `RN102_BASELINE` JSON record. It records the p95 of 180 Rust bridge commits after 20 warmup strokes, Flutter's reported p95 build and raster times during 24 simulated strokes on the 200-stroke page, and the process resident memory after drawing. The test uses a 1200 × 800 Flutter view at device pixel ratio 1. Use the same build mode and host conditions for comparisons. Treat the integration runner's near-zero raster readings as uninformative. The optional hardware checks cover physical pen latency, pressure, and palm rejection.

To measure RN-243 notebook scrolling, run `RN_INK_BENCH=1 RN_ANDROID_PROFILE=1 ./scripts/test-android-device.sh <emulator-serial>` or append `--dart-define=RN_INK_BENCH=true` to the iPad integration test command. The test sends 288 scroll updates from page 128 to 134 and back in a 256-page notebook. It compares grid paper alone with 400 synthetic strokes per page using in-memory snapshots. Compare the same device, graphics backend and build mode. The RN243 output includes build and raster p95 in microseconds and a count of frames where either stage exceeds 16.67 ms. This is a 60 Hz budget check. It does not measure display presentation or disk access.

To measure RN-223 grid scrolling, prefix the Android test script with `RN_GRID_BENCH=true` or append `--dart-define=RN_GRID_BENCH=true` to the iPad test command. This seeds 32 notebooks and 32 pages with a scanned-page image and 175 simulated strokes per preview. Compare `RN_GRID_BENCH` frame timings on the same device and build mode. The wait metric measures visible preview widget availability. Image decoding can finish later.

To compare RN-212 eraser previews, run `RN_ERASER_BENCH=1 RN_ANDROID_PROFILE=1 ./scripts/test-android-device.sh <emulator-serial>`. Each `RN212_ERASE` line measures three 115-event sweeps on the same 200-stroke fixture. The input timer covers controller processing, excluding rendering and disk writes. Each sweep is cancelled to keep the fixture identical. The 8.33 ms count is a reference for 120 Hz, not a dropped-frame count. Check frame build times separately and use hardware for end-to-end latency.

To measure RN-211 opening time, run the optional benchmark separately from the integration suite. Compare the median of three `RN211_OPEN` readings per format on the same device and build mode. The benchmark simulates incoming files with the library already open and measures through editor mount.

```sh
RN_DOCUMENT_BENCH=1 RN_ANDROID_PROFILE=1 ./scripts/test-android-device.sh <emulator-serial>
(cd app && flutter test integration_test/notebook_test.dart -d <ipad-simulator-id> --dart-define=RN_DOCUMENT_BENCH=true)
```

### Optional Galaxy Tab S9 checks

Enable USB debugging and authorize this Mac on the tablet. For a wireless connection, enable **Wireless debugging** and pair the Mac from **Pair device with pairing code**. Use `adb pair <ip>:<pairing-port>` and, if needed, connect with the separate address shown on the Wireless debugging screen using `adb connect <ip>:<connection-port>`. Pass the tablet serial to `scripts/test-android-device.sh` for an isolated integration run. [Android device setup](https://developer.android.com/studio/run/device)

1. Enable Developer options and USB debugging. Connect the tablet, authorize the Mac, and check `adb devices -l`. Run `flutter run -d <device-id>` from `app/`, or install the Android arm64 debug APK.
2. In portrait and landscape, draw dots, slow curves, fast diagonals, crosshatching and strokes with light-to-heavy pressure. Rest a palm on the display before and during S Pen contact. Try touch with **Draw with finger** off, then on.
3. Draw overlapping pen and highlighter strokes. Add a page, navigate back, then reopen from the toolbar and compare position, widths and opacity. With the save complete, force-stop and relaunch the app. Repeat in airplane mode. Use temporary test notes when intentionally killing the app mid-save.
4. In the library, create a nested folder, move a notebook into it and open it from that folder. After relaunch, check folder membership, page order and the saved library preferences. Repeat in portrait, landscape, dark appearance and Hebrew. Toggle **Hold to draw shapes** under **Settings → Note editor → Handwriting & drawing** and check that the choice persists without moving the page controls. Pinch and pan before and after writing, and check that ink stays aligned. Repeat the pinch with finger drawing enabled and confirm that it does not leave a stroke.
5. For measurements use `flutter run --profile -d <device-id>`. Record model, OS, refresh mode, Flutter version and commit. From DevTools record p50/p95/p99 build and raster frame times, memory after warming up and reopening a dense page, and the `Commit notebook stroke` timeline spans. Record pen-tip-to-ink with a high-speed external camera, measuring both median and p95 over at least 30 comparable strokes. At 120 Hz each frame is 8.33 ms and at 60 Hz it is 16.67 ms. The Rust benchmark measures core processing and filesystem costs on the machine running it.

### Optional iPad Air checks

Run the same checks with Apple Pencil, using the iPad's reported refresh rate. Verify pressure and tilt on the exact Pencil and iPad combination.
