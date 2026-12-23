# Galaxy Tab S9 benchmark session

This report collects the December 23, 2026 physical-device measurements, including the earlier pilots and the final cold-start and idle runs. All runs used the same Galaxy Tab S9 Wi-Fi (SM-X710), Android 17, build X710XXS6FZL2, with USB ADB and Wi-Fi enabled. The tablet was used in landscape for the PDF tests. The apps were Rust Note 0.15.1 (23), Goodnotes 2.0.16 (334956), and Notability 1.16.1 (1160001). Android opened Goodnotes in Samsung Internet 31.0.0.81. Existing accounts, local libraries, caches, and compilation state were retained.

## Reference results

| App or process group | Cold start to first display, median (range) | Foreground idle resident PSS | Foreground idle swap PSS | Foreground idle CPU |
| --- | ---: | ---: | ---: | ---: |
| Rust Note | 220 ms (175–749) | 295.93 MiB | 80.09 MiB | 0.000% |
| Notability | 803 ms (636–3,132) | 464.30 MiB | 95.68 MiB | 5.873% |
| Goodnotes launcher | — | 38.99 MiB | 14.50 MiB | 0.592% |
| Samsung Internet activity serving Goodnotes | 496.5 ms (414–622) | — | — | — |
| Samsung Internet shared process group | — | 2,262.28 MiB | 1,068.94 MiB | 28.145% |

Cold start used 20 accepted trials per app. Idle results are medians of three 15-second samples per app on page 1 of the same synthetic eight-page PDF. CPU is expressed as percent of one core. At the available counter resolution, Rust Note's median idle CPU rounded to zero. PSS apportions shared pages, with swap reported separately. Goodnotes' launcher and browser host measurements cannot establish Goodnotes-only RAM or CPU. A browser activity can display before the library is usable.

The cold-start comparison supports **220 ms versus 803 ms to Android's first display** on this device. The matched-document idle comparison supports **36% lower resident PSS for Rust Note than Notability** under these conditions. Both figures describe one tablet and one session. The PDF reopen and gesture pilots below have additional limitations and should stay alongside the methodology if shared.

## Run and verify the reference benchmarks

1. Enable USB debugging, connect the unlocked tablet, and confirm the device is authorized with `adb devices -l`. Install Python 3.9 or newer and Android Platform Tools. Complete onboarding and let any initial sync finish. [ADB setup](https://developer.android.com/tools/adb#Enabling).
2. Run the [cold-start procedure](../galaxy-tab-s9-cold-start/README.md). The runner returns Home, waits 400 ms, and calls `am start -S -W` for the target launcher. It rotates the app order and records the raw response and the foreground activity after 1,200 ms. It accepts successful cold rows with a positive `TotalTime`, the expected displayed package, and the expected sole resumed package. Force-stopping the Goodnotes launcher leaves Samsung Internet's shared state intact.
3. Run the [idle procedure and fixture generator](../galaxy-tab-s9-idle/README.md). Open page 1 of the same file in each app and leave the device untouched. The runner settles for 15 seconds, takes three CPU counter deltas over approximately 15 seconds each, and records PSS and swap PSS after each window. No data or caches are cleared by either runner.

From the repository root, recalculate all reference and pilot summaries with the saved inputs.

```sh
python3 scripts/benchmark-android-launch.py --summarize docs/benchmarks/galaxy-tab-s9-cold-start/launch.json
python3 docs/benchmarks/galaxy-tab-s9-idle/verify.py docs/benchmarks/galaxy-tab-s9-idle/*.json
python3 docs/benchmarks/galaxy-tab-s9-session/pilot/summarize.py
```

These commands verify arithmetic and inclusion rules. Physical reruns can vary with OS and app versions, thermal state, background activity, and browser state. Report all attempts and use separate runs for different devices or scenarios.

## Earlier launch and idle measurements

The first launch pilot stopped in round 11 when foreground verification failed. It also contained a Rust Note trial with a mismatched resumed activity. Accepted medians were 246 ms for Rust Note (9/10), 551 ms for the Goodnotes browser activity (11/11), and 752.5 ms for Notability (10/11). The following 20-round run allowed more transition time and kept the pilot separate.

| App | Earlier 20-round median | Range | Accepted |
| --- | ---: | ---: | ---: |
| Rust Note | 233.5 ms | 171–404 ms | 20/20 |
| Goodnotes browser activity | 498.5 ms | 403–595 ms | 18/20 |
| Notability | 704 ms | 597–3,301 ms | 20/20 |

Goodnotes round 10 ended on the Android permission controller. Round 12 had no verified resumed activity. Both were excluded. The later reference launch run accepted all 60 trials. [Initial launch pilot CSV](pilot/launch-pilot.csv) · [Earlier launch run CSV](pilot/launch.csv).

The first idle pilot used each app's existing foreground view, an eight-second settle, and three approximately five-second CPU windows. These are a separate scenario from the matched-document idle run.

| Process group | Median resident PSS | Median CPU (% of one core) |
| --- | ---: | ---: |
| Rust Note | 291.61 MiB | 0.000% |
| Notability | 298.46 MiB | 83.962% |
| Goodnotes launcher | 42.79 MiB | 1.941% |
| Samsung Internet shared processes | 3,189.19 MiB | 26.791% |

[Initial idle CSV](pilot/idle_resources.csv) · [Initial idle runner](pilot/resources.py) · [Earlier launch runner](pilot/launch.py).

## PDF import and reopen pilot

Goodnotes initially showed a subscription prompt and a three-editable-notebook limit. An authorized notebook deletion freed one slot. Goodnotes then rejected the 6.61 MB, 12-page raster PDF under the 5 MB limit shown by the app. The 4.41 MB, eight-page raster PDF opened in all three apps. Goodnotes used **New → Import**. Rust Note and Notability used **Files → Downloads → Share**. Notability showed nine pages in the resulting note from the eight-page source. These were import checks. No repeated import timings were collected.

The [PDF generator](../galaxy-tab-s9-idle/make-fixture.py) accepts an output path and page count. The reference eight-page file's SHA-256 is `62f85c9b014ef89ee470e3fef4925c4982c8088dddfe9154aa4d63ea41197a86`. For the 12-page attempt it is `783ecc8edb38fb5239d9fe2b4877cdecfab181bacab559760ff3b7505b0e6028`.

The reopen pilot ran ten accepted trials per app in blocks, with the app running and the document already imported. Goodnotes needed a double-tap from the library. Rust Note and Notability used one tap. The host clock started before sending the input. The runner polled Android screenshots, resized them to grayscale, and matched the editor against local reference images. The last nonmatching capture start and first matching capture end bound the observed change. ADB input, capture, transfer, and frame-processing delay widen those bounds.

| App | Median lower–upper timing bounds | Accepted trials |
| --- | ---: | ---: |
| Rust Note | 87.5–1,697.5 ms | 10 |
| Goodnotes | 648.5–1,971 ms | 10 |
| Notability | 77.5–1,057.5 ms | 10 |

The bounds overlap. They cannot support a precise speed ranking or establish when scrolling first responds. The earlier setup run had an unverified Goodnotes editor and an unverified Notability library. [Setup CSV](pilot/pdf-open-pilot.csv) · [Ten-trial reopen CSV](pilot/pdf_open.csv) · [Reopen runner](pilot/pdf_open.py).

To repeat the exploratory method, copy the [pilot scripts](pilot/) into a temporary working directory first. The original scripts write CSVs beside themselves. Use Python 3.10 or newer, ADB, and ImageMagick 7. Import the generated PDF into each app. While its library and then page 1 are visible, save fresh reference images with `adb exec-out screencap -p > NAME.png`. Use both `KEY-library.png` and `KEY-editor.png` for each key in the reopen script (`rust`, `goodnotes`, `notability`). Check the open, close, and Goodnotes modal coordinates in the script against your device before running anything. Then run `python3 pdf_open.py` from the temporary directory. The original references showed existing notebooks and are omitted from the archive.

## PDF gesture pilot

The script sent four upward touchscreen swipes at fixed coordinates, each lasting 350 ms, with 200 ms between gestures and a 300 ms delay before the final CPU sample. It recorded after-gesture PSS and attempted to return to the first page before repeating. Apps kept their existing zoom. The first Goodnotes invocation could not verify page 1. A manual reopen enabled a three-sample retry.

| Process group | Median CPU time during sample | Median PSS after sample |
| --- | ---: | ---: |
| Rust Note | 1.52 s | 362.35 MiB |
| Notability | 3.24 s | 716.28 MiB |
| Goodnotes launcher | 0.00 s | 43.34 MiB |
| Samsung Internet shared processes | 2.94 s | 2,476.27 MiB |

A mark was later observed on the Goodnotes fixture. The script verified a matching first page before or after gestures, but it did not verify equivalent scrolling or distance traveled. Treat these as resource measurements for replayed touch input. The earlier scroll CPU and RAM comparisons are excluded from marketing claims. Repeat only on disposable test documents, with finger drawing disabled where applicable, and verify comparable page movement before using the data as a scroll benchmark. The [gesture runner](pilot/pdf_scroll.py) uses the same temporary workspace and reference images as the reopen runner. [Initial gesture CSV](pilot/pdf_scroll.csv) · [Goodnotes retry CSV](pilot/pdf_scroll_goodnotes.csv).

## How Rust Note tests are run

The tablet benchmark exercised installed Android releases. Product correctness has its own [development checks](../../../CONTRIBUTING.md#checks-and-builds) and [emulator and simulator acceptance procedure](../../../CONTRIBUTING.md#required-emulator-and-simulator-checks). The commands below illustrate those suites. They were not rerun as part of this benchmark session.

```sh
# From the repository root
cargo +1.99.1 test --locked --manifest-path rust/Cargo.toml --workspace

# Flutter host tests
(cd app && flutter test test)

# Android tablet emulator with an isolated test app and data sandbox
./scripts/test-android-device.sh <emulator-serial>

# Booted iPad simulator
(cd app && flutter test integration_test/notebook_test.dart -d <ipad-simulator-id>)
```

The Rust suite exercises the notebook engine and storage. Flutter host tests cover controller and widget behavior. Device integration tests exercise tablet workflows including handwriting, navigation, persistence, and backup. Android's integration runner uses a separate package ID so it can run alongside the release app. Use the [roadmap evidence](../../roadmap.md) to see which checks ran for individual changes. This session produced no iPad benchmark measurements.
