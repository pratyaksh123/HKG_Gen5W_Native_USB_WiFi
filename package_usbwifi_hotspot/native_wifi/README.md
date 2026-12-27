# Native USB Wi-Fi (`tether`) installation and troubleshooting

This guide covers the USB adapter’s hotspot on Gen5W head units. The [adapter compatibility list](../../README.md#usb-adapter-compatibility) lists the USB IDs in the driver. NEMESIS lists the background service as `wlan`.

## Before installing

Use a US Gen5W, with or without factory Wi-Fi, and a USB adapter matched by the bundled `88x2bu` driver. The hotspot uses channel 149 (5 GHz), or channel 6 (2.4 GHz) if the driver refuses that. The [package manifest](NEMESIS.data) lists the packages it needs. NEMESIS blocks installation alongside `usbwifi.hotspot`.

```sh
adb shell 'getprop ro.board.platform; cat /proc/sys/kernel/osrelease; cat /proc/version; ls -l /system/bin/hostapd; ls /sys/class/net; cat /proc/modules'
```

Proceed only on `tcc897x` or `tcc803x` with kernel `3.18.24-tcc` and an existing `/system/bin/hostapd`. The installer checks all three. Those checks cannot confirm the exact vendor kernel ABI. If the car already has an interface named `tether`, the service does not start.

## Install and verify

1. In Enhanced Phone Projection choose **Projection Network → External adapter** (`projection_net=2`).
2. If `usbwifi.hotspot` is installed, unplug the Wi-Fi adapter, uninstall it in NEMESIS and reboot to clear its driver.
3. Extract `HKG_T3U_Tether.zip` onto a FAT32 stick. Its root should contain `NEMESIS.data` and `packages/usbwifi.native.zip`. Install through NEMESIS, remove the stick, connect the Wi-Fi adapter and reboot.
4. Open **Native USB Wi-Fi Driver for Gen5W** in NEMESIS. Look for Realtek tether, an IPv4 address and a published hotspot. Pair through the unit's wireless projection UI. The phone should join `Gen5W-USB-` followed by four characters.
5. Play audio. Check the new session for `%tether`, a Wi-Fi transport classification and a main audio stream start. An IP address alone does not establish that CarPlay audio works.

```sh
adb shell 'ls /proc/net/rtl88x2bu; ip -4 addr show dev tether; ls -l /data/nemesis/epp/external-ap'
adb shell 'logcat -d' | grep -Ei 'HKG-WLAN|hostapd|AirPlay session started|transportType|audio stream'
```

Logs can contain phone names, Bluetooth addresses and song titles. Check them before sharing.

| Symptom | What to check |
| --- | --- |
| NEMESIS reports missing metadata | Check that `NEMESIS.data` is at the USB root. Run `unzip -t packages/usbwifi.native.zip` from that root on a computer. A corrupt driver entry can also cause this message. |
| `Reboot to change it` in `wlan.log` | An earlier version’s or another package’s `88x2bu` driver is still loaded. |
| `The hotspot did not start` in `wlan.log` | Check the `hostapd` lines in logcat. |
| The iPhone does not join | Check that EPP is set to **External adapter** and that the status screen says the hotspot is published. |
| CarPlay connects but audio stays on the phone | Look for the session interface and `transportType(Wireless)` in logcat. Save the transport and audio lines if it says Wired. |
| The service log is empty | Look for the `HKG-WLAN` tag in logcat. The service also writes `wlan.log` in its installed package directory. |

## Troubleshooting USB reconnection

When the adapter is unplugged, the driver unregisters `tether` and the hotspot stops. It starts again when the adapter returns.

1. Reboot after updating to load the new kernel module. With the vehicle parked, start CarPlay and play music.
2. Record the interface index using the command below. Unplug the Wi-Fi adapter and check that `tether` disappears.
3. Reconnect the Wi-Fi adapter and run the command again. Expect `tether` with a new index, an IPv4 address and one `Replug detected` message for this reconnect.
4. Confirm CarPlay and audio resume. Repeat with a quick replug. If recovery fails, capture the interface list and logcat before rebooting.

```sh
adb shell 'ls /sys/class/net; cat /sys/class/net/tether/ifindex; ip -4 addr show dev tether'
adb shell 'logcat -d' | grep -Ei 'HKG-WLAN|hostapd|transportType'
```

## Link and address events

The service uses Linux route Netlink to watch for `tether` appearing or disappearing and IPv4 addresses being added or removed. It checks Realtek ownership through `/proc/net/rtl88x2bu/tether`.

The ARM helper `bin/wlan-watch` subscribes before the first state check and passes the socket to the shell on file descriptor 3. Events that arrive while the hotspot starts stay queued. The first check covers a dongle that was already connected at boot. A new interface index after an earlier one restarts the hotspot and triggers one iAP2 request, 15 seconds later so that `projection.carplay-aa` has seen the new hotspot. Repeated events on the same interface do not trigger another request.

Look for `Listening for tether link and IPv4 events` or `Netlink unavailable` in `wlan.log`.

## Roll back

Uninstall `usbwifi.native`, unplug the adapter and reboot to unload the driver. Set the projection network back to its earlier setting. The package changes no system files. It leaves the hotspot's name and password in `/data/misc/wifi/usbwifi/network`, so that a phone finds it again after an update or a reinstall.

## Build and test

From the repository root, with Docker (Linux amd64 support), curl, shasum, Bash and Python 3 installed, run

```sh
bash package_usbwifi_hotspot/native_wifi/test.sh
sh package_usbwifi_hotspot/native_wifi/build.sh
```

The build verifies the source archives, applies the [native driver patches](../kernel_build/build_both_ko.sh) and builds a driver for each platform. The build also cross-compiles the two static ARM helpers and runs their tests under QEMU and mksh in an offline container. After editing only the helpers, run `sh package_usbwifi_hotspot/native_wifi/build-watch.sh` before repacking. To repack the existing driver and helpers after a shell edit, run `python3 package_usbwifi_hotspot/native_wifi/package.py`.

The service loads the matching Realtek module with `ifname=tether`. `bin/tether-ap` runs a copy of the car's `hostapd` and answers DHCP over a packet socket bound to `tether`. It stops the hotspot and removes `external-ap` when the service ends, even if the service is killed. The subnet is set in both `wifi.sh` and `tether-ap.c`. There are no NAT rules and no DNS server.
