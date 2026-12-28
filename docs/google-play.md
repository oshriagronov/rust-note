# Rust Note on Google Play

## Store listing draft

**App name** — Rust Note

**Short description** — Handwrite, organize and export offline notebooks on your Android tablet.

**Full description**

Write by hand on your tablet, mark up PDF pages and PowerPoint slides, or start with a blank page. Choose pens, pencils and highlighters, straighten shapes, and move handwriting with the lasso.

Group notebooks in folders, find them by title and keep favorites close. Switch between paged notebooks and an infinite canvas. English and Hebrew interfaces are included.

Work offline without an account. Export pages as PDF or images, share editable notebooks or back up your whole library to a location you choose. Keep a separate backup before changing devices or uninstalling the app.

## Console review

1. In [Play Console](https://play.google.com/console/), choose **All apps → Create app**. Use English, Rust Note, App and Free. The account owner reviews the declarations and supplies a monitored support email.
2. Under **Store presence → Main store listing**, add the text above, a 512 × 512 icon, a 1024 × 500 feature graphic and tablet screenshots using sample notes. Check crops and the tablet device catalog. The current bundle is ARM64 and requests at least 600 dp smallest width.
3. Under **Policy and programs → App content**, use the [privacy policy](https://github.com/oshriagronov/rust-note/blob/main/PRIVACY.md) after the update is on main. Check that it opens signed out. No account or restricted access is needed. There are no ads. Complete the age, target audience and content rating forms based on the intended audience and shipped features.
4. [Data safety](https://support.google.com/googleplay/android-developer/answer/10787469) draft for the Play build only: no developer collection or sharing identified. Notes, handwriting, photos, imported files and settings are processed locally. Review user-directed exports, file providers, backup behavior and the final dependency list before attesting. Reassess whenever the app changes. The direct APK checks GitHub only when requested or enabled.

## Signing and upgrades

- Confirm availability of `org.rustnote.rust_note` before the first upload. To preserve in-place updates from the public APK, choose the existing **app signing key** when enrolling in [Play App Signing](https://developer.android.com/studio/publish/app-signing). Compare its SHA-256 certificate fingerprint with the GitHub APK. A different signing identity can prevent updates. Do not uninstall a user's app to work around a mismatch.
- Create a separate PKCS12 **upload key** with a single password. Back it up securely and register the public upload certificate in Play Console. Do not put the app signing key in the upload environment.
- In GitHub **Settings → Environments**, protect `play-upload` with a `v*` tag-only deployment rule and reviewer approval. Set secrets `PLAY_UPLOAD_KEYSTORE_BASE64` (single-line base64), `PLAY_UPLOAD_PASSWORD`, `PLAY_UPLOAD_ALIAS` and variable `PLAY_UPLOAD_SHA256` (upload certificate fingerprint). Keep values out of logs and commits.
- Under **Actions → Google Play bundle preview → Run workflow**, select an approved annotated release tag and enable signing. The signing job checks the release tag and pinned certificate. Download `play-upload-signed`. No workflow publishes to Play.
- For **Testing → Internal testing**, use a build number greater than every previous track upload. Verify the delivered signing certificate, tablet eligibility, offline launch, About, 16 KB device support and an upgrade over sample data on a dedicated test device. Check that notebooks reopen and remain editable. Record track results before any rollout. Keep personal installations out of these tests.
