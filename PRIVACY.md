# Rust Note Privacy Policy

Rust Note works offline on Android tablets and iPad without an account. Your notebooks stay on your device unless you share them or a service such as device backup copies them. Rust Note has no server for your notes. The app sends no analytics or crash reports to the developers and contains no advertising or tracking SDKs.

## What Rust Note saves on your device

| Information | How Rust Note uses it |
| --- | --- |
| Notebook titles, creation dates, pages, handwriting, shapes, typed text, photos and imported documents | To save, display and export your work. Rust Note converts PDF pages and PowerPoint slides to images on your device. |
| Stroke positions, timing, pressure and pen angles when available | To reproduce your handwriting and let you edit it. |
| Editing history, including earlier versions of marks and objects | To support undo and redo across sessions. |
| Folders, favorites, recent activity, last viewed pages and preferences | To organize your library, reopen notebooks and remember your settings. |
| Direct Android APK only — automatic update preference and time of the last automatic check attempt | To control when the app checks for a new release. |

When you cut or copy a selection, Rust Note keeps a copy in memory so you can paste it across notebooks while the app is open. The app also uses temporary files to prepare imports and exports.

## When information leaves your device

**Updates.** Google Play and iPad builds never check GitHub for updates. Your distribution service handles updates separately.

**Direct Android APK only.** Automatic checks are off by default. Under **Settings → About → Updates**, you can tap **Check for update** or turn on **Check for new version automatically**. When enabled, Rust Note checks after the library opens, at most once every 24 hours.

Rust Note asks GitHub for the latest public release and compares versions on your device. The request includes no notebook content or installed version. GitHub receives your IP address and request details such as the time and requested URL. See the [GitHub General Privacy Statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

If you choose to update, Android downloads the package from GitHub and asks you to approve installation.

**External links.** Opening the repository or privacy policy launches your browser. GitHub receives normal browser requests. Rust Note does not attach notebook content.

**Photos and files.** You can take a photo with the camera or select photos and documents through your device. You can manage camera and photo permissions in device settings. If you choose a cloud file, your file provider may download it for you.

**Sharing and backups.** The app sends the exported file to the destination you choose. PDF, JPG and PNG exports show the selected pages. **Editable `.note` files and `.rustnote` library backups include editing history and can reveal erased content.** Rust Note does not encrypt these files. Review the contents and destination before sharing.

Your device may also back up or transfer app data according to your system settings. File providers, receiving apps and backup services handle their copies under their own privacy policies.

## How to delete your data

Deleted notebooks stay in **Settings → Recently deleted** until you remove them. They never expire automatically. To remove a notebook from local storage, select **Delete permanently** there and confirm.

Delete exported files, original imports and device backups separately wherever you saved them. Deleting a notebook cannot recall copies you shared with others.

## Privacy questions

You can ask general questions in the [Rust Note issue tracker](https://github.com/oshriagronov/rust-note/issues). Issues are public. Keep private notes, backups and personal details out of posts and screenshots.
