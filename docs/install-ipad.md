# Install Rust Note on your iPad

Use SideStore to install Rust Note with a **free Apple Account**. You’ll use a computer and cable for the first setup. After that, you can install updates from your iPad over Wi-Fi.

**Already using SideStore?** Connect the VPN you use with it and [skip to adding Rust Note](#4-add-rust-note-and-install-it).

## Before you start

Have your iPad, its passcode, a USB cable, a Mac or a Windows or Linux computer, Wi-Fi, and the free Apple Account you’ll use for SideStore. Rust Note requires **iPadOS 15 or later**. To check your version, open **Settings → General → About** on the iPad. [SideStore requirements and computer setup](https://docs.sidestore.io/docs/installation/prerequisites)

SideStore also needs a VPN app for installs and refreshes. Use [WireGuard from the App Store](https://apps.apple.com/app/wireguard/id1441195209) for a new setup. If you already have **LocalDevVPN** and it works with SideStore, you can keep using it. As of December 2026, the LocalDevVPN App Store listing is unavailable. [SideStore’s WireGuard instructions](https://github.com/SideStore/SideStore/issues/1826#issuecomment-7758189009)

## 1. Install SideStore from your computer

### On a Mac

Open [iloader’s official download page](https://iloader.app/) and choose **macOS → DMG Installer**. Open the downloaded file, then drag **iloader** into **Applications**. Continue with [connecting your iPad](#connect-your-ipad-and-install-sidestore).

### On Windows

1. Install [iTunes for Windows](https://www.apple.com/itunes/download/win64) so Windows can talk to your iPad. The [Microsoft Store version](https://apps.microsoft.com/detail/9pb2mz1zmb1s) is also available.
2. Open [iloader’s official download page](https://iloader.app/) and choose **Windows → MSI Installer**. Open the downloaded file and follow the installer prompts.
3. Open **iloader** from the **Start** menu and continue with [connecting your iPad](#connect-your-ipad-and-install-sidestore).

If the installer reports a compatibility problem, check **Settings → System → About → System type**. SideStore lists 32-bit Windows and Windows 10 on Arm as unsupported. [Official Windows requirements](https://docs.sidestore.io/docs/installation/prerequisites)

### On Linux

1. Install **usbmuxd** so Linux can see your iPad over USB. Search for `usbmuxd` in your software manager, or open **Terminal** and run the command for your system.

   **Ubuntu or Debian**

   ```sh
   sudo apt update
   sudo apt install usbmuxd
   ```

   **Fedora**

   ```sh
   sudo dnf install usbmuxd
   ```

2. Open the [official iloader downloads](https://github.com/nab138/iloader/releases/latest). Choose the Linux file for your system. If you’re unsure which processor you have, run `uname -m` in Terminal and match the result below.

   | Your Linux system | Intel or AMD (`x86_64`) | Arm (`aarch64`) |
   | --- | --- | --- |
   | Ubuntu or Debian | `iloader-linux-amd64.deb` | `iloader-linux-arm64.deb` |
   | Fedora or openSUSE | `iloader-linux-x86_64.rpm` | `iloader-linux-aarch64.rpm` |
   | Other Linux systems | `iloader-linux-amd64.AppImage` | `iloader-linux-aarch64.AppImage` |

3. Open the `.deb` or `.rpm` in your software installer, click **Install**, then start **iloader** from the apps menu. For an AppImage, right-click the downloaded file, open **Properties → Permissions**, allow it to run as a program, then double-click it. Continue with [connecting your iPad](#connect-your-ipad-and-install-sidestore). [Official Linux setup instructions](https://docs.sidestore.io/docs/installation/prerequisites)

### Connect your iPad and install SideStore

1. Plug the unlocked iPad into your computer. If the iPad asks whether to trust your computer, tap **Trust** and enter the iPad’s passcode.
2. Open **iloader** and sign in with your Apple Account. If Apple asks for a verification code, enter it in iloader.
3. Select your iPad under **iDevice**, then click **SideStore (Stable)** or **Install SideStore (Stable)**. Wait for SideStore to appear on the iPad’s Home Screen. [Official SideStore install steps](https://docs.sidestore.io/docs/installation/install)

<img width="720" alt="iloader window with the Apple ID panel on the left, the selected device above, and SideStore (Stable) as the first button under Installers" src="https://github.com/user-attachments/assets/93cd135d-6d89-46ee-9b9f-12c596806911">

*The example uses an iPhone. Select your iPad in the same device list, then choose the first SideStore button.* [iloader screenshot](https://github.com/nab138/iloader#readme)

## 2. Allow SideStore to open on your iPad

1. On the iPad, go to **Settings → General → VPN & Device Management**. Under **Developer App**, tap the account you used in iloader.
2. Tap **Trust** for that account. If you see **Allow & Restart**, tap it. After the iPad restarts, unlock it with your passcode. [SideStore’s iPad setup steps](https://docs.sidestore.io/docs/installation/install)
3. If your iPad runs **iPadOS 16 or later**, go to **Settings → Privacy & Security → Developer Mode**. Turn it on and tap **Restart**. Unlock the iPad after the restart and confirm **Turn On** or **Enable**. On iPadOS 15, skip this step. [Apple’s Developer Mode guide](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

## 3. Connect SideStore and refresh it once

**Already have LocalDevVPN?** Open it on the iPad, tap **Connect**, and allow the VPN setup if prompted. Then [finish signing in to SideStore](#finish-signing-in).

**Using WireGuard for the first time?** Keep the iPad connected to Wi-Fi and follow these steps on the iPad.

```mermaid
flowchart TD
    A["SideStore · Export WireGuard Config"] --> B["WireGuard · Import the file and switch it on"]
    B --> C["SideStore · Enable and start EMProxy"]
```

1. Open SideStore and go to **Settings → User Customizations**. Tap the share button beside **Export WireGuard Config**, choose **Save to Files**, and save `SideStore.conf` somewhere easy to find, such as **Downloads**.
2. Open **WireGuard**. Tap **Add a tunnel** or **+**, choose **Create from file or archive**, and pick `SideStore.conf`. Allow the VPN setup if prompted, then turn on the **SideStore** switch in WireGuard.
3. Go back to **SideStore → Settings → User Customizations**. Turn on **EMProxy (WireGuard) Server** and tap **Restart Now** when asked. Open SideStore again.
4. In SideStore, find **Developer Options** under **Settings** and tap **Start EMProxy**. This starts the connection SideStore uses with WireGuard. [SideStore’s WireGuard instructions](https://github.com/SideStore/SideStore/issues/1826#issuecomment-7758189009)

### Finish signing in

1. With Wi-Fi and your VPN connected, sign in to **SideStore** using the same Apple Account you used in iloader.
2. Tap **My Apps**, find the **SideStore** row, and tap the button showing how many days are left. If SideStore closes during this first refresh, open it again once it finishes. [SideStore’s first-refresh instructions](https://docs.sidestore.io/docs/installation/install)

<img width="310" alt="SideStore My Apps screen with a green 7 DAYS refresh button beside SideStore and a Refresh All button near the top" src="https://raw.githubusercontent.com/SideStore/assets/9a8761e02d992fc191943fcda76da03080f95fbd/screenshots/light/apps.png">

*Tap the green days button on the **SideStore** row during setup. Use **Refresh All** later to renew both SideStore and Rust Note.* [SideStore screenshot](https://github.com/SideStore/assets/tree/main/screenshots/light)

## 4. Add Rust Note and install it

A **source** is the address SideStore checks for Rust Note and its updates. Add it once.

1. Copy the source address below on your iPad.

   ```text
   https://github.com/oshriagronov/rust-note/releases/latest/download/sidestore.json
   ```

2. In SideStore, tap **Browse → Sources → +**. If your version has a separate **Sources** tab, open it and tap **+** there.
3. Paste the address, then tap **Add** or **Add Source** to confirm. Open the **Rust Note** source.
4. Tap **Rust Note**, then tap **FREE** or **Install**. Wait for Rust Note’s icon to appear on the Home Screen, then open it. [SideStore’s source guide](https://docs.sidestore.io/docs/advanced/app-sources)

<img width="310" alt="SideStore Browse tab selected at the bottom and the Sources button in the upper-right corner" src="https://raw.githubusercontent.com/SideStore/assets/9a8761e02d992fc191943fcda76da03080f95fbd/screenshots/light/browse.png">

*The sample shows where **Browse** and **Sources** are. After adding the link, look for **Rust Note** in your source list.* [SideStore screenshot](https://github.com/SideStore/assets/tree/main/screenshots/light)

## Keep Rust Note working

| When | What to do |
| --- | --- |
| A new version is available | Connect to Wi-Fi and turn on your VPN. Open **SideStore → My Apps** and tap **Update** beside Rust Note. Leave your current installation in place so the update can keep your notebooks. |
| The days counter is getting low | Open **SideStore → My Apps → Refresh All** with Wi-Fi and your VPN connected. Refresh renews the seven-day period for your existing apps. |
| You are moving from a Rust Note copy installed another way | Use **Share → Note** in the original copy to export your notebooks as `.rustnote` backups before changing the installation. |

A free Apple Account has room for three active apps installed this way, including SideStore. [SideStore FAQ](https://docs.sidestore.io/docs/faq)

### If something gets stuck

- **iloader doesn’t see your iPad.** Unlock the iPad, reconnect the cable, accept **Trust** on the iPad, then click **Refresh** in iloader.
- **Windows still doesn’t see your iPad.** If iTunes is installed but the iPad is still missing, try [Apple Devices from the Microsoft Store](https://apps.microsoft.com/detail/9np83lwlpz9k). Then reconnect the iPad and try again. [SideStore’s Windows setup notes](https://docs.sidestore.io/docs/installation/prerequisites)
- **Linux still doesn’t see your iPad.** Check that `usbmuxd` is installed, unlock the iPad, and reconnect the USB cable. Then click **Refresh** in iloader. [SideStore’s Linux setup notes](https://docs.sidestore.io/docs/installation/prerequisites)
- **Developer Mode is missing.** Finish the first install in iloader, then check **Settings → Privacy & Security** again. [Apple’s Developer Mode guide](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
- **Export WireGuard Config is missing.** Install the current **SideStore (Stable)** from iloader with the same Apple Account and check **User Customizations** again. [SideStore’s WireGuard instructions](https://github.com/SideStore/SideStore/issues/1826#issuecomment-7758189009)
- **Install, Update, or Refresh fails.** Check that Wi-Fi and the VPN are connected. If you use WireGuard, reopen SideStore and tap **Start EMProxy** again. [SideStore troubleshooting](https://docs.sidestore.io/docs/troubleshooting/common-issues)

## Official SideStore references

- [SideStore installation guide](https://docs.sidestore.io/docs/installation/install)
- [SideStore setup requirements for Mac, Windows, Linux and Chromebook](https://docs.sidestore.io/docs/installation/prerequisites)
- [SideStore guide to adding app sources](https://docs.sidestore.io/docs/advanced/app-sources)
