# Android foreground idle benchmark

This benchmark measures app-process CPU time and RAM while the first page of a fixed PDF is visible and the tablet receives no input. The reference device was a Galaxy Tab S9 Wi-Fi (SM-X710) on Android 17, build X710XXS6FZL2. USB was connected, Wi-Fi was enabled, and apps were run full-screen in landscape with their existing accounts and default PDF zoom. The published files capture a single session with three samples per app. Results vary with device, app version, account state, browser session, and background activity.

## Reference results

| Process group | Median resident PSS | Median swap PSS | Median CPU (% of one core) | Raw report |
| --- | ---: | ---: | ---: | --- |
| Rust Note 0.15.1 | 295.93 MiB | 80.09 MiB | 0.000% | [Rust Note](rust-note.json) |
| Notability 1.16.1 | 464.30 MiB | 95.68 MiB | 5.873% | [Notability](notability.json) |
| Goodnotes 2.0.16 launcher | 38.99 MiB | 14.50 MiB | 0.592% | [Goodnotes and browser](goodnotes.json) |
| Samsung Internet 31.0.0.81 shared processes | 2,262.28 MiB | 1,068.94 MiB | 28.145% | [Goodnotes and browser](goodnotes.json) |

## Reproduce

1. Install Python 3.9+ and [Android Platform Tools](https://developer.android.com/tools/releases/platform-tools). Enable Developer options and USB debugging on the tablet, connect by USB, and confirm `adb devices -l` shows one authorized device. [Android USB debugging instructions](https://developer.android.com/tools/adb#Enabling).
2. Install the app releases listed in the reference JSON reports. Complete onboarding and sync before measuring. Use landscape and the normal full-screen app view. Set the screen timeout long enough for a 70-second run, leave the tablet connected to USB, and keep Wi-Fi and display settings consistent across apps.
3. From the repository root, generate the eight-page grayscale PDF and copy it to the tablet.

   ```sh
   python3 docs/benchmarks/galaxy-tab-s9-idle/make-fixture.py /tmp/Rust-Note-Benchmark-8p.pdf 8
   adb push /tmp/Rust-Note-Benchmark-8p.pdf /sdcard/Download/Rust-Note-Benchmark-8p.pdf
   ```

   Reference PDF SHA-256 is `62f85c9b014ef89ee470e3fef4925c4982c8088dddfe9154aa4d63ea41197a86`. The generator uses the host's zlib, which can produce a different compressed byte stream while preserving the pages. Use the same generated file for all three apps.
4. Import the PDF once into each app. In Goodnotes use **New → Import**. For Rust Note and Notability, open **Files → Downloads**, select the PDF, and use **Share → Rust Note** or **Share → Notability**. Leave page 1 visible without menus or dialogs. Run only that app's command and leave the screen untouched until it finishes. Run from a machine with only the intended device connected or set `ANDROID_SERIAL`.

   ```sh
   python3 scripts/benchmark-android-idle.py org.rustnote.rust_note \
     --scenario 'Page 1 of eight-page synthetic PDF, landscape' --output rust-note-local.json

   python3 scripts/benchmark-android-idle.py com.gingerlabs.notability \
     --scenario 'Page 1 of eight-page synthetic PDF, landscape' --output notability-local.json

   python3 scripts/benchmark-android-idle.py com.goodnotes.android.app \
     --host-package com.sec.android.app.sbrowser \
     --scenario 'Page 1 of eight-page synthetic PDF, landscape' --output goodnotes-local.json
   ```

   Goodnotes used Samsung Internet on the reference tablet. Where another browser handles the custom tab, supply its package name. The two process groups are recorded separately. Keep existing browser tabs and other browser activity in mind when interpreting the host measurements.

## Verify

```sh
python3 docs/benchmarks/galaxy-tab-s9-idle/verify.py docs/benchmarks/galaxy-tab-s9-idle/*.json
```

Pass the local JSON files to the same command to check a new run. The verifier recalculates each sample and median from the saved per-process inputs. To independently check one sample, subtract each process's starting CPU tick count from its ending count and sum the differences. Divide by the device clock tick rate and elapsed seconds, then multiply by 100 to obtain the percentage of one core. Sum the process PSS values and divide by 1,024 to obtain MiB. A percentage can exceed 100 when multiple cores are active. A zero means the sampled counters did not advance at the available resolution.

The runner waits 15 seconds, samples CPU for approximately 15 seconds three times, and records a PSS snapshot after each CPU window. PSS allocates a proportional share of shared resident memory. Swap PSS is reported separately. Process attribution uses exact package names and their colon-suffixed process names. The runner checks the foreground activity and process identity at sample boundaries. It cannot verify the visible page or detect brief intervening focus changes. [Android PSS documentation](https://developer.android.com/topic/performance/memory/guide/tools-overview#dumpsys-meminfo).

The Goodnotes launcher reading excludes its browser renderer. The Samsung Internet reading includes shared browser activity and memory and cannot be attributed to Goodnotes alone. The reference Goodnotes copy had a mark on page 1 from the earlier gesture pilot. That earlier pilot should be excluded from scroll-performance claims because gesture behavior was not matched across apps. This benchmark measures foreground idle, with the display awake. It provides no battery, background-idle, peak RAM, or scrolling measurements.
