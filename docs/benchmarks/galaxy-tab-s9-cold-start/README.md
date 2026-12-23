# Android cold-start first display

The benchmark measures Android's Activity Manager launch time on a Galaxy Tab S9 Wi-Fi (SM-X710). Each trial starts from Home and force-stops the target application before launching its launcher activity. The test preserves existing app data, cache, compilation state, and account settings. The order rotates across the three apps. The benchmark uses USB ADB with Wi-Fi enabled.

The measured endpoint is Android's initial activity display. An app can show a placeholder, editor, or other screen before its notebook library is usable. Goodnotes opens a Samsung Internet custom tab on this tablet. A Goodnotes trial measures that browser activity's first display, with the existing browser process state. These results do not measure time to a usable Goodnotes library. [Android launch metrics](https://developer.android.com/topic/performance/issues/launch-time).

## Reference results

| App or displayed activity | Median | Range | Accepted trials |
| --- | ---: | ---: | ---: |
| Rust Note 0.15.1 | 220 ms | 175–749 ms | 20/20 |
| Notability 1.16.1 | 803 ms | 636–3,132 ms | 20/20 |
| Goodnotes 2.0.16 via Samsung Internet 31.0.0.81 | 496.5 ms | 414–622 ms | 20/20 |

## Reproduce

1. Set up [ADB and USB debugging](https://developer.android.com/tools/adb#Enabling) and check that the intended tablet is connected with `adb devices -l`. Unlock it and allow enough screen-on time for the run.
2. Install the app versions in [the raw report](launch.json), complete onboarding, and open each app once. Leave Wi-Fi on. Keep the tablet in its normal full-screen mode and avoid interacting with the tablet while the benchmark is running.
3. From the repository root, run the benchmark with Python 3.9 or newer.

   ```sh
   python3 scripts/benchmark-android-launch.py --rounds 20 --output launch-local.json
   ```

   If Goodnotes uses a different browser, pass its Android package with `--goodnotes-browser`. Use `ANDROID_SERIAL` when multiple ADB devices are connected. The script returns Home, pauses 400 ms, and runs `adb shell am start -S -W -n COMPONENT`. After another 1,200 ms it records Android's resumed activity.

## Verify

```sh
python3 scripts/benchmark-android-launch.py --summarize docs/benchmarks/galaxy-tab-s9-cold-start/launch.json
```

The raw report keeps Android's unmodified launch command output and the later resumed activity for every attempt. The summary includes trials where Android reports `Status: ok`, `LaunchState: COLD`, and a positive `TotalTime`, and where both the displayed activity and the single resumed activity belong to the expected package. Permission prompts, missing activities, and other foreground packages fail that check. The script prints accepted counts, excluded round numbers, and the median and range. Use the same command with a locally captured report to repeat the calculation. Device state, app versions, and browser state can shift the results between runs.
