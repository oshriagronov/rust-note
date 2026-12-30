# Working on Rust Note

Rust Note is a free, open-source, local-first handwriting notebook for Android tablets and iPad. Android tablet emulator and iPad simulator runs are independently optional for pre-merge acceptance. Physical testing is optional on the Galaxy Tab S9 with S Pen and iPad Air with Apple Pencil. Keep both platforms buildable without a paid Apple account.

## Start here

1. Read the [roadmap](docs/roadmap.md) for the relevant work group, task ID, dependencies, and acceptance checks. Let the contributor's requested scope determine what to work on.
2. Read the relevant sections of the [architecture](docs/architecture.md), [file format](docs/file-format.md), and [development guide](CONTRIBUTING.md) before editing.
3. Check the worktree before writing. Preserve local changes and keep patches focused on the requested task.

## Feature workflow

- Work on one roadmap feature at a time. Before starting, pull the latest changes into `main` and check local and remote branches for an existing branch for that feature. Continue on the existing branch if one exists; otherwise, create a branch from the updated `main` named exactly after the roadmap ID, such as `RN-103`, and push it immediately so others can see the work is underway. Use a different branch for each feature.
- Commit and push feature work as it progresses. During development, use quick host checks as needed for the change, such as formatting, static analysis, or focused unit or widget tests.
- Once development is finished and the feature is ready to merge into `main`, pull the latest `main` changes into the feature branch and resolve any conflicts while preserving both the feature and existing functionality. Then run the applicable acceptance checks and regressions for affected features already on `main`. Merge the verified branch into `main` and push `main` only after those checks pass and the user approves the feature as done.
- Bump the app version in `app/pubspec.yaml` only when app changes are merged into `main` or committed directly to `main`. Choose the major, minor, or patch increment according to the changes, and increment the build number after `+` for each bump. Include the bump in the merge or direct commit, not in feature-branch commits. Do not bump the app version for documentation-only, Markdown-only, or other changes that do not affect the app.
- After each approved merge of app changes to `main`, push `main` and then push an annotated `v<version>` tag on the final merge commit. Use the version from `app/pubspec.yaml` without the build number (for example, `v0.11.1`). The [release packaging workflow](CONTRIBUTING.md#release-packages) publishes the GitHub release with release notes and both verified packages. Do not move or overwrite an existing tag. Do not create tags or GitHub releases for documentation-only or other merges that do not affect the app.
- For AI-assisted commits, use the user's Git identity as both author and committer. Add a `Co-authored-by: <agent name> <agent email>` trailer to the commit message for each contributing AI agent, using its verified attribution identity and including its model in the name when known. Separate the trailers from the commit description with a blank line. Use an email associated with the agent's GitHub account when available so GitHub can link the co-author; do not invent an identity, email, or model.

## Code ownership

| Location | Responsibility |
| --- | --- |
| `rust/crates/notebook` | Authoritative notebook data, identifiers, validation, ink processing, document commands, and storage |
| `rust/crates/bridge` | Typed asynchronous Flutter APIs and the opaque Rust session |
| `app/lib/features` and `app/lib/rendering` | Tablet UI, pointer routing, transient previews, and painting Rust geometry |
| `app/android` and `app/ios` | Platform packaging and integrations |
| `scripts/` | Test packages and isolated Android integration runs. Local signing and package output stay outside version control. |

## Engineering rules

- All contributors must follow the app’s [English and Hebrew terminology](docs/architecture.md#ui-terminology) when adding or changing UI text, including menus, dialogs, messages, tooltips and accessibility labels. Reuse the agreed terms in both languages. When introducing a new term, add both translations to the table and update affected tests.

- Keep coordinates page-relative. Paint active input immediately in Flutter, then hand off completed strokes to Rust asynchronously. Preserve update order and display the pending preview until the committed stroke can replace it.
- Put committed editing commands, IDs, validation, and serialization in Rust. Maintain typed bridge calls and transfer incremental updates for small edits.
- Preserve the last good notebook when writes, retries, recovery, or migration fail. Test reopening data from prior supported versions before changing the schema. Update the file-format documentation in the same change.
- Update handwritten bridge APIs before regenerating Rust and Dart bindings with `app/flutter_rust_bridge.yaml`. Keep the bridge runtime and generator versions aligned and leave generated files to the generator.
- Keep native Swift or Kotlin code and new dependencies proportional to a measured need. Check maintenance and licensing for new dependencies. Keep account, cloud, backend, collaboration, AI, web, and desktop features outside the project scope. Audio features are limited to local notebook recording, editing, and offline playback.
- Keep tablet layouts usable in portrait and landscape, with Hebrew RTL for UI and handwriting coordinates independent of writing direction.

## Popup menus

- Use the shared theme and controls in `app/lib/popup_menu.dart` for popup menus, including settings choices and long-press actions, and for non-tool editor dialogs and library rename and deletion dialogs. Open these dialogs with `showAppDialog`. Drawing tool panels such as line style, width and color use their own visual controls and surfaces with the shared fade. Keep square corners, a thin neutral outline, a near-black surface in dark mode and white in light mode. Avoid local shape, tint or elevation overrides.
- Open menus with `AppMenuButton` or `showAppMenu`. Custom panels use `showFadingPopup`. Fade the whole panel at its final size in 160 ms and honor reduced motion. Avoid unfolding or staggered rows.
- Use `popupAction` for text-only actions with regular 16 logical pixel labels, 52 logical pixel minimum rows and 24 logical pixels of horizontal padding. Separate related groups with `popupDivider` and isolate Delete at the bottom. Preserve selection indicators and visual tool samples where needed. Mirror alignment in Hebrew.
- The folder long-press menu is the reference layout. Group Insert folder, then Edit and Rename together, then Delete. Keep the two inset rules and the existing deletion confirmation.

## Verification and updates

- Run the applicable host checks and regressions before merging. Either or both simulated platforms may be skipped without blocking a merge, including when a roadmap entry lists both. Honor explicit requests to test a platform. Run selected simulations locally and keep them out of GitHub CI/CD workflows. Record results and skipped platforms in the roadmap. Investigate failures and report unresolved issues.
- Run checks through [scripts/check.sh](scripts/check.sh) whenever it covers the task. Use the summary and exit status. Open a full log only when its check fails, starting with the relevant error lines. Keep passing logs and backup fixtures out of chat. For checks outside the runner, redirect output to a local log and follow the same rule.
- During development use `./scripts/check.sh quick diff` for docs, `quick rust` or `quick flutter` for formatting and analysis, or append a Rust test filter or Flutter test file for a focused run. At app acceptance run the Rust and Flutter host checks listed in CONTRIBUTING.md. When testing both platforms, use `./scripts/check.sh premerge <android-serial> <ipad-id>`, adding `--backup` for two-way transfers. Use [performance mode](CONTRIBUTING.md#local-check-runner) for relevant device benchmarks.
- Use the pinned toolchains and commands in [CONTRIBUTING.md](CONTRIBUTING.md). Apply this guide's timing to the checks listed there and in the roadmap. Reserve full test suites, benchmarks, device builds, and emulator or simulator runs for pre-merge verification. For documentation-only changes, use a quick diff check.
- For optional Android emulator testing, use [scripts/test-android-device.sh](scripts/test-android-device.sh) so Flutter uses the isolated test package ID and sandbox. For optional iPad testing, run the Flutter integration suite on a booted iPad simulator. For backup or performance changes, see the [cross-platform fixture and Android profile checks](CONTRIBUTING.md#optional-emulator-and-simulator-checks). For packaging changes, exercise the [device build script](scripts/build-device.sh) and check the artifacts it reports.
- State which paths were verified on a host, emulator or simulator, or physical device. Report untested signing or device-dependent behavior explicitly. Use device measurements for handwriting latency, pressure, and palm rejection claims.
- Update the affected [roadmap](docs/roadmap.md) row and its verification evidence when the task changes status. Revise this guide when repository paths, build commands, team practices, or established constraints change. Record long-lived design decisions in the architecture document.
- Keep active roadmap tasks and their details ahead of completed work. When a task becomes Done, move its complete row to the corresponding group in the collapsed Completed tasks section and move its details to the collapsed completed verification section. Preserve its ID, acceptance checks, verification evidence and links.
- When pre-merge acceptance checks pass, commit the roadmap completion update and any final changes for that step together, then push the feature branch. Use a concise, clear Git commit message that describes what changed, such as `feat: add notebook folders and page navigation`.
