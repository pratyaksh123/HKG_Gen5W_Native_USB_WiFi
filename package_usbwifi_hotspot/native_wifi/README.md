# Native USB Wi-Fi (`wlan0`) installation and troubleshooting

This guide covers Android’s native hotspot on Gen5W head units without factory Wi-Fi. The [adapter compatibility list](../../README.md#usb-adapter-compatibility) distinguishes USB IDs in the driver from hardware tested in a vehicle. NEMESIS lists the background service as `wlan`.

## Before installing

Use a US Gen5W **without factory Wi-Fi** and a USB adapter matched by the bundled `88x2bu` driver. The driver uses the US channel plan without forcing a channel. The [package manifest](NEMESIS.data) requires `usb-handler` 1.17 or later and `wireless.projection` 2.0.8 or later. NEMESIS blocks installation alongside `usbwifi.hotspot`.

Check the unit before changing packages. Keep a copy of your existing settings and installer. Android’s stock hotspot settings control the SSID and password.

```sh
adb shell 'getprop ro.board.platform; cat /proc/sys/kernel/osrelease; cat /proc/version; ls -l /system/wifi/bcmdhd.ko; ls /sys/class/net; cat /proc/modules'
```

Proceed only on `tcc897x` or `tcc803x` with kernel `3.18.24-tcc` and an existing `/system/wifi/bcmdhd.ko`. The installer checks the platform and release. Those checks cannot confirm the exact vendor kernel ABI. If another radio owns `wlan0` or the stock Broadcom module is loaded, the service refuses to take over.

## Install and verify

1. In Enhanced Phone Projection 4.1.0 choose **Projection Network → Built-in** (`projection_net=1`). External adapter mode looks for `rtwlan0` or `rtwlan1`. Leave the car's Wi-Fi client mode off.
2. Unplug the Wi-Fi adapter, uninstall `usbwifi.hotspot` in NEMESIS and reboot to clear its driver. Keep `wireless.projection` installed. Verify your stock hotspot has a valid WPA2 name and password. The helper can copy them to the projection entry in `softap.conf`.
3. Extract `HKG_T3U_Native_WLAN0.zip` onto a FAT32 stick. Its root should contain `NEMESIS.data` and `packages/usbwifi.native.zip`. Install through NEMESIS, remove the stick, connect the Wi-Fi adapter and reboot.
4. Open **Native USB Wi-Fi Driver for Gen5W** in NEMESIS. Look for an active HAL bind, Realtek wlan0 and a hotspot IPv4 address. Pair through the unit's wireless projection UI. The phone should use the stock hotspot.
5. Play audio. Check the new session for `%wlan0`, a Wi-Fi transport classification and a main audio stream start. An IP address alone does not establish that CarPlay audio works.

```sh
adb shell 'getprop persist.wifi.state; ls /proc/net/rtl88x2bu; ip -4 addr show dev wlan0; grep bcmdhd /proc/mounts'
adb shell 'logcat -d' | grep -Ei 'HKG-WLAN|WifiService|WifiMonitor|hostapd|AirPlay session started|transportType|audio stream'
```

| Symptom | What to check |
| --- | --- |
| NEMESIS reports missing metadata | Check that `NEMESIS.data` is at the USB root. Run `unzip -t packages/usbwifi.native.zip` from that root on a computer. A corrupt driver entry can also cause this message. |
| No IPv4 address on `wlan0` | Check the HAL bind, `persist.wifi.state` (expected `3`), WifiService and hostapd logs. |
| CarPlay connects but audio stays on the phone | Check EPP is set to **Built-in**. Look for the session interface and `transportType(Wireless)` in logcat. Save the transport and audio lines if it says Wired. |
| The service log is empty | Look for the `HKG-WLAN` tag in logcat. The service also writes `wlan.log` in its installed package directory. |

## Troubleshooting USB reconnection

When the adapter is unplugged, the driver unregisters `wlan0` and Android’s Wi-Fi HAL handles unloading `bcmdhd`. If projection fails to reconnect, check whether Android sees the new interface.

1. Reboot after updating to load the new kernel module. With the vehicle parked, start CarPlay and play music.
2. Record the interface index using the command below. Unplug the Wi-Fi adapter and check that `wlan0` disappears.
3. Reconnect the Wi-Fi adapter and run the command again. Expect `wlan0` with a new index, an IPv4 address and one `Replug detected` message for this reconnect.
4. Confirm CarPlay and audio resume. Repeat with a quick replug. If recovery fails, capture the interface list and logcat before rebooting.

```sh
adb shell 'ls /sys/class/net; cat /sys/class/net/wlan0/ifindex; ip -4 addr show dev wlan0'
adb shell 'logcat -d' | grep -Ei 'HKG-WLAN|interfaceAdded|interfaceRemoved|hostapd|transportType'
```

## Link and address events

The service uses Linux route Netlink to watch for `wlan0` appearing or disappearing and IPv4 addresses being added or removed. It checks Realtek ownership through `/proc/net/rtl88x2bu/wlan0`. A physical USB insertion alone cannot start projection until the driver registers the interface.

The ARM helper `bin/wlan-watch` subscribes before the first state check and passes the socket to the shell on file descriptor 3. Events that arrive while Android is processing a request stay queued. The first check covers a dongle that was already connected at boot. When the adapter is absent or has an address, the service blocks until something changes. A new interface index after a previous ready connection triggers one iAP2 request once IPv4 is present. Repeated link events and address changes on the same interface do not trigger another request.

The service checks Android boot and Wi-Fi readiness every second until both are ready. Hotspot retries stay five seconds apart. If the helper is unavailable or Netlink fails, the service keeps those intervals and polls every five seconds when idle. Look for `Listening for wlan0 link and IPv4 events` or `Netlink unavailable` in `wlan.log`.

## Roll back

Uninstall `usbwifi.native`, unplug the adapter and reboot. The bind mount is temporary and the original system driver file stays intact. Reboot clears both modules. Reinstall the original HKG package for the separate hotspot and restore the previous projection network setting. Android's synchronized hotspot credentials can persist. Restore them in the stock UI if needed.

## Build and test

From the repository root, with Docker (Linux amd64 support), curl, shasum, Bash and Python 3 installed, run

```sh
bash package_usbwifi_hotspot/native_wifi/test.sh
sh package_usbwifi_hotspot/native_wifi/build.sh
```

The build verifies the source archives, applies the [native driver patches](../kernel_build/build_both_ko.sh) and builds a driver and HAL compatibility module for each platform. The build also cross-compiles the static ARM listener and runs its tests under QEMU and mksh in an offline container. After editing only the listener, run `sh package_usbwifi_hotspot/native_wifi/build-watch.sh` before repacking. To repack existing native modules and listener after a shell edit, run `python3 package_usbwifi_hotspot/native_wifi/package.py`.

The service loads the matching Realtek module with `ifname=wlan0` and bind-mounts the matching compatibility module over the path Android loads. The latter returns ENODEV unless the Realtek driver owns wlan0. The service relies on wireless.projection to set `persist.wifi.state=3` and uses its `NemAp native` helper to synchronize the stored credentials. It requests the stock hotspot via PhoneProjection, tries `NemAp up` if needed and requests an iAP2 session on reconnect. It runs no HKG hostapd, DHCP server or NAT rules.
