# Native USB Wi-Fi for Gen5W

## Unreleased

- The adapter is now `tether` instead of `wlan0`, with a hotspot of its own. Choose **Projection Network → External adapter** in Enhanced Phone Projection, and reboot after updating.
- The car’s own Wi-Fi is no longer touched, so the package also installs on cars that have it. The `bcmdhd` compatibility module is gone.
- Needs `wireless.projection` 2.0.10 and `projection.carplay-aa` 1.0.25 or later.
- This fork now builds only `usbwifi.native`. The Android shell and kernel module checks run directly in the native packager.
- Removed the standalone AP/STA installer, dashboard, OTA assets and separate Wi-Fi daemons. For that package’s history, see the [original HKG changelog](https://github.com/GRT47/HKG_5W_USB_Wlan/blob/v2.0.12/CHANGELOG.md).

## 1.1.2

- Left `bcmdhd` unloading to Android’s Wi-Fi HAL during hotspot shutdown. The native service still resets its interface tracking on disconnect.

## 1.1.1

- Changed physical USB disconnect handling to unregister the old network interface, allowing the next adapter connection to reuse `wlan0`.

## 1.1.0

- Added Netlink monitoring for link and IPv4 changes. The service rechecks partially initialized adapters and requests a new iAP2 session when a new interface gets an address.
- Confirmed wireless CarPlay audio on a Hyundai Santa Fe with the Archer T3U. Unplugging during projection left the old interface registered.
