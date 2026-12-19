# Native USB Wi-Fi Driver for Gen5W

The `usbwifi.native` driver enables wireless CarPlay on Hyundai and Kia Standard-class Gen5W head units without factory Wi-Fi. It lets Android use a compatible Realtek USB adapter as its primary Wi-Fi interface, `wlan0`, and run the head unit’s built-in hotspot.

The driver’s service uses `wireless.projection` to sync the hotspot credentials with those sent to the iPhone and asks PhoneProjection to start the hotspot. Since Android sees the adapter as `wlan0`, choose **Projection Network → Built-in** in Enhanced Phone Projection (EPP).

> [!IMPORTANT]
> This experimental build uses the US channel plan. Install it only on a head unit without factory Wi-Fi. It conflicts with `usbwifi.hotspot`. For the separate hotspot and Wi-Fi client package, see the [original HKG project](https://github.com/GRT47/HKG_5W_USB_Wlan).

## USB adapter compatibility

**Check the USB ID before choosing an adapter.** The driver recognizes 17 IDs, including the Archer T3U Nano.

| TP-Link adapter | USB ID | Compatibility |
| --- | --- | --- |
| Archer T3U | `2357:012d` | Confirmed on a Hyundai Santa Fe |
| Archer T3U Nano | `2357:012e` | Driver match |
| Archer T3U Plus V1 | `2357:0138` | Driver match |
| Archer T4U V3 | `2357:0115` | Driver match |

<details>
<summary>13 more USB IDs in the native driver</summary>

| Vendor | Model examples | USB IDs |
| --- | --- | --- |
| ASUS | USB-AC55 B1, USB-AC53 Nano | `0b05:1841`, `0b05:184c` |
| D-Link | DWA-182, DWA-181 A1, DWA-183 | `2001:331c`, `2001:331e`, `2001:331f` |
| Edimax | EW-7822ULC, EW-7822UTC | `7392:b822`, `7392:c822` |
| Linksys | Includes WUSB3600 v2 | `13b1:0043`, `13b1:0045` |
| NETGEAR | A6150 | `0846:9055` |
| Realtek | OEM adapters | `0bda:b812`, `0bda:b82c` |
| TRENDnet | TEW-808UBM | `20f4:808a` |

</details>

## Head unit and software requirements

| Component | Requirements and tested setup |
| --- | --- |
| Head unit | US Gen5W without factory Wi-Fi. The build uses the US channel plan. |
| Platform | `tcc897x` and `tcc803x` |
| Kernel | `3.18.24-tcc` with an existing `/system/wifi/bcmdhd.ko`. The release string alone cannot guarantee module compatibility. |
| Package dependencies | `usb-handler` 1.17 or later and `wireless.projection` 2.0.8 or later |
| Tested projection setup | NEMESIS 1.17.4, Enhanced Phone Projection (EPP) 4.1.0, `projection.carplay-aa` 1.0.14 and `wireless.projection` 2.0.8 |

**Tested on a US Hyundai Santa Fe** with a `tcc897x` head unit and an Archer T3U. Wireless CarPlay plays music and navigation prompts through the car speakers, uses the car microphone for Siri, shows directions on the instrument cluster and reconnects after a vehicle restart.

## Build and install

If you already have a native installer ZIP, skip the build. To create one from the repository root, use Docker with Linux amd64 support, Bash, Python 3, curl and shasum.

```sh
sh package_usbwifi_hotspot/native_wifi/build.sh
```

The build creates `HKG_T3U_Native_WLAN0.zip` in the repository root. The [native build guide](package_usbwifi_hotspot/native_wifi/README.md#build-and-test) covers tests and repackaging.

1. Park the vehicle. Save your existing hotspot settings and installer. If `usbwifi.hotspot` is installed, unplug the Wi-Fi adapter, uninstall that package and reboot to clear the old driver.
2. In EPP, set **Projection Network → Built-in** (`projection_net=1`). Leave Wi-Fi client mode off and check that the stock hotspot has a valid WPA2 name and password.
3. Extract the **outer ZIP** to a FAT32 USB stick. Keep the inner ZIP intact. The stick should contain these paths at its root.

   ```text
   NEMESIS.data
   packages/usbwifi.native.zip
   ```

4. Install through NEMESIS. Remove the installer stick, plug in the Wi-Fi adapter and reboot to load the driver. Reboot after driver updates too.
5. Open **Native USB Wi-Fi Driver for Gen5W** in NEMESIS. Confirm the HAL bind is active, Realtek owns `wlan0` and it has an IPv4 address. For wireless CarPlay, pair the iPhone through the head unit’s wireless projection screen, then test music and Siri.

For logs, USB reconnection troubleshooting and removal instructions, see the [installation and troubleshooting guide](package_usbwifi_hotspot/native_wifi/README.md#install-and-verify).

## How it works

The USB adapter supplies the radio. Android runs the hotspot, assigns IP addresses and manages connected devices. The package makes the radio available where Android expects it and detects when a replacement interface needs a new projection session.

```mermaid
flowchart TD
    USB["USB Wi-Fi adapter"] --> RTL["Realtek driver registers wlan0"]
    RTL --> OS["Linux link and IPv4 events"]
    OS --> Watch["wlan-watch wakes the service"]
    Watch --> Check{"Realtek owns wlan0?"}
    Check -->|No| Wait["Wait for the adapter or recheck initialization"]
    Check -->|Yes| Sync["On a new interface, sync credentials with NemAp"]
    Sync --> IP{"Does wlan0 have IPv4?"}
    IP -->|No| AP["Request Android SoftAP through PhoneProjection"]
    AP -->|Address assigned| OS
    IP -->|Yes| New{"New interface since the last ready connection?"}
    New -->|Yes| Session["Request a new iAP2 session"]
    New -->|First connection or same interface| Idle["Wait for the next change"]
    Session --> Idle
```

### How Android gets a native Wi-Fi interface

The [driver build](package_usbwifi_hotspot/native_wifi/modules.sh) produces a pair of kernel modules for each supported platform. The [service](package_usbwifi_hotspot/native_wifi/service.sh) loads the Realtek driver, `88x2bu.ko`, with `ifname=wlan0`. Android’s Wi-Fi hardware abstraction layer (HAL) still expects to load a Broadcom module at `/system/wifi/bcmdhd.ko`.

A small [compatibility module](package_usbwifi_hotspot/native_wifi/bcmdhd.c) handles that request. The service temporarily mounts it over the path Android already uses, leaving the original file intact. When Android loads the module, it looks up `wlan0` and asks the Realtek driver whether it owns that interface. If the adapter is absent or another driver owns the interface, the check fails with `ENODEV`.

Once Android finishes booting and `persist.wifi.state` reaches `3`, the service uses `NemAp native` from `wireless.projection` to synchronize the hotspot credentials. If `wlan0` has no IPv4 address, it asks PhoneProjection to start Android’s hotspot. This is why **Built-in** is the right EPP setting even though the radio plugs into USB.

### How the watcher avoids missing a reconnect

An adapter can disappear and come back while the service is still waiting for Android to finish a command. By the time the command returns, checking for an interface named `wlan0` alone would make it look as though nothing happened.

The [wlan-watch helper](package_usbwifi_hotspot/native_wifi/wlan-watch.c) handles this with one Linux Netlink socket and two design choices.

- **Subscribe before checking.** The helper subscribes to link and IPv4 address changes before the first state check. It passes the open socket to the shell as file descriptor 3. While the shell runs Android commands, the kernel queues notifications on that socket. Each time the service waits again, it uses the same subscription.
- **Read the current state after waking.** A notification tells the service when to look. The service checks Realtek ownership, the interface index (`ifindex`) and the current IPv4 address. If the socket buffer overflows, the helper wakes the service to read those values again.

### Why the interface index matters

Linux can reuse the name `wlan0` after unplugging the adapter. The driver unregisters the old interface, and the new one gets a fresh index. The service remembers the last index that had an IPv4 address. Here’s an example of what it sees during one session.

| Event | Interface index | Service response |
| --- | --- | --- |
| First connection gets IPv4 | 5 | Remember 5 and let normal pairing proceed. |
| Android renews the address | 5 | Keep the existing session. |
| Adapter returns before the service sees it disappear | 8 | Synchronize credentials and wait for IPv4. |
| Replacement interface gets IPv4 | 8 | Request a new iAP2 session and remember 8. |
| More link notifications arrive | 8 | Skip duplicate session requests. |

In steady state, the watcher sleeps until the kernel reports a change. If Linux registers the interface before the Realtek driver entry appears, or vice versa, the service checks again after one second. If the hotspot still lacks IPv4, it tries `NemAp up` up to three times at five-second intervals. A late address notification can still wake the service after those retries. If Netlink is unavailable, the service falls back to five-second checks.

## Updates

This fork builds only `usbwifi.native`. To update it, install the new native ZIP through NEMESIS and reboot. The original HKG dashboard and OTA channel apply only to the standalone package.

## Credits

Built on [GRT47’s HKG USB Wi-Fi project](https://github.com/GRT47/HKG_5W_USB_Wlan). Thanks to [@mohavved](https://github.com/xwtk/hmg_nemesis/issues/213#issuecomment-7666855550) for describing the native Wi-Fi approach and [@distantsoil](https://github.com/xwtk/hmg_nemesis/issues/213#issuecomment-7785074600) for helping diagnose the CarPlay transport issue in [NEMESIS issue #213](https://github.com/xwtk/hmg_nemesis/issues/213).
