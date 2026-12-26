# Install Rust Note on your iPad with Sideloadly

You’ll need an iPad running iPadOS 15 or later, a Mac or Windows PC, a USB cable and a free Apple Account. You can install and refresh Rust Note without a VPN.

With a free account, the app’s signature expires after **7 days**. **After installation, Sideloadly should renew Rust Note automatically over Wi-Fi** once you enable AutoRefresh and set up Wi-Fi sync. You can then unplug the USB cable.

## 1. Download Sideloadly and Rust Note

1. On your computer, [download and install Sideloadly](https://sideloadly.io/). On Windows, use the iTunes and iCloud installers linked on that page.
2. Open the [latest Rust Note release](https://github.com/oshriagronov/rust-note/releases/latest). Under **Assets**, download the file ending in `.ipa`.
3. Connect your iPad to your computer by USB. Unlock the iPad and tap **Trust** if prompted.

## 2. Sign and install Rust Note

1. Open Sideloadly and drag the `.ipa` file onto the **IPA** icon.
2. Select your iPad under **iDevice** and enter your Apple Account email in **Apple ID**.
3. Hover over the circular arrows beside **Start**. If the tooltip says **AutoRefresh [disabled]**, click the arrows once and check that it says **AutoRefresh [enabled]**.
4. Click **Start**. Enter your Apple Account password and verification code if prompted. Wait for the Rust Note icon to appear on your iPad.

![Sideloadly on Windows with the pointer over the circular arrows to the left of Start. The tooltip reads AutoRefresh [enabled].](sideloadly-autorefresh.png)

*The example shows an iPhone. Select your iPad in the device list.*

## 3. Open Rust Note for the first time

1. On iPadOS 16 or later, open **Settings → Privacy & Security → Developer Mode**. Turn it on, restart your iPad and confirm when prompted.
2. Open **Settings → General → VPN & Device Management**. Under **Developer App**, select the Apple Account you used in Sideloadly and follow the prompts to trust it.
3. Open **Rust Note**.

## 4. Set up wireless automatic refresh

Keep the cable connected while you set up Wi-Fi sync.

- **Mac** — Open **Finder**, select your iPad under **Locations**, then open **General**. Select **Show this iPad when on Wi-Fi** and click **Apply**.
- **Windows** — Open **iTunes**, click the iPad icon and go to **Summary → Options**. Select **Sync with this iPad over Wi-Fi** and click **Apply** or **Sync**.

Disconnect the cable and check that Sideloadly can see your iPad while both devices are on the same Wi-Fi network. If the iPad is missing, wake its screen and open Finder or iTunes again.

### Test wireless refresh with the cable unplugged

1. Click the Sideloadly icon in the Mac menu bar or Windows system tray. On Windows, check the hidden icons if needed.
2. Set the Sideloadly background service (Daemon) to start when you sign in.
3. Open **Current Installs**, find **Rust Note** under your iPad and check how much time remains before it expires. Choose **Refresh Now** for Rust Note and wait for a successful refresh notification.

Sideloadly tries to renew the signature when it detects your iPad close to the expiration date. During the last few days before expiry, make sure both devices share the same Wi-Fi network while your computer is awake and the daemon is running. You can also refresh over USB. [How Sideloadly refreshes apps](https://sideloadly.io/faq)

## 5. Renew or update Rust Note

**If Rust Note stops opening**, connect your iPad by USB and choose **Current Installs → your iPad → Rust Note → Refresh Now**. If Rust Note is missing from **Current Installs**, repeat the installation in section 2 with AutoRefresh enabled.

**To install a new version**, back up your notebooks, download the latest `.ipa` and repeat the installation in section 2. Automatic refresh renews the installed version. Rust Note’s in-app update button opens SideStore.

**Keep Rust Note installed.** Deleting it can erase your local notebooks. Use the same Apple Account and bundle ID (app identifier) each time so Sideloadly can install over the existing copy. If you originally set a custom bundle ID, use it again.

For help with pairing, signing or renewal, see the [Sideloadly FAQ](https://sideloadly.io/faq).
