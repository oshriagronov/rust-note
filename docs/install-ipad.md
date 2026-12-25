# Install Rust Note on your iPad with SideStore

If you have a Mac or Windows PC, you can also [install Rust Note with Sideloadly](install-sideloadly.md) without a VPN.

## Set up SideStore

Rust Note requires iPadOS 15 or later and works with a free Apple Account. Follow the [official installation guide](https://docs.sidestore.io/docs/installation/install) to install SideStore. If you need a VPN for SideStore, try **WireGuard** when you reach the VPN step.

### Export the WireGuard configuration from SideStore

1. Install [WireGuard](https://apps.apple.com/app/wireguard/id1441195209) on your iPad and connect to Wi-Fi. Disconnect any other active VPN.
2. In **SideStore**, tap **Settings → User Customizations**. Scroll down and tap **Export WireGuard Config**.
3. In the share sheet, tap **Save to Files**, choose a folder under **On My iPad** and tap **Save**. Remember where you saved `SideStore.conf`.
4. Back in **User Customizations**, turn on **EMProxy (WireGuard) Server** if it’s off. SideStore may close when you enable it.
5. Open **WireGuard**, tap **+ → Create from file or archive** and select `SideStore.conf` from the folder you chose. Allow WireGuard to add a VPN configuration when prompted.
6. Turn on the **SideStore** tunnel in WireGuard. Reopen SideStore and sign in with the Apple Account you used to install it. In **My Apps**, tap the days remaining beside **SideStore** to refresh it. After a successful refresh, a free account should show **7 DAYS**.

If **Export WireGuard Config** is missing, follow the VPN instructions for your version in the [SideStore installation guide](https://docs.sidestore.io/docs/installation/install). If you already have a working SideStore VPN, you can keep using it. [WireGuard setup in the SideStore issue tracker](https://github.com/SideStore/SideStore/issues/1838)

## Add Rust Note and install it

Connect your iPad to Wi-Fi and turn on the **SideStore** tunnel in WireGuard or your existing SideStore VPN. You only need to add the Rust Note source once.

<!-- Link to the Rust Note homepage here once its Add to SideStore button is live. -->

1. Copy the source address below on your iPad.

   ```text
   https://github.com/oshriagronov/rust-note/releases/latest/download/sidestore.json
   ```

2. In SideStore, tap **Browse → Sources → +**. If your version has a separate **Sources** tab, open it and tap **+** there.
3. Paste the address, then tap **Add** or **Add Source** to confirm. Open the **Rust Note** source.
4. Tap **Rust Note**, then tap **FREE** or **Install**. Wait for Rust Note’s icon to appear on the Home Screen, then open it. [SideStore’s source guide](https://docs.sidestore.io/docs/advanced/app-sources)

<img width="310" alt="SideStore Browse tab selected at the bottom and the Sources button in the upper-right corner" src="https://raw.githubusercontent.com/SideStore/assets/9a8761e02d992fc191943fcda76da03080f95fbd/screenshots/light/browse.png">

*The sample shows where **Browse** and **Sources** are. After adding the link, look for **Rust Note** in your source list.* [SideStore screenshot](https://github.com/SideStore/assets/tree/main/screenshots/light)

## Refresh and update Rust Note

With a free Apple Account, refresh Rust Note and SideStore before their **7-day** signatures expire. On Wi-Fi, turn on the SideStore tunnel, open **SideStore → My Apps** and tap **Refresh All**. You can do this directly on your iPad without reconnecting to a computer.

To install a newer Rust Note release, tap **Update** next to Rust Note in **My Apps**.
