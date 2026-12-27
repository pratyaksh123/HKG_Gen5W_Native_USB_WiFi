# Native USB Wi-Fi Driver for Gen5W

The `usbwifi.native` driver adds wireless CarPlay to Hyundai and Kia Standard-class Gen5W head units through a compatible Realtek USB Wi-Fi adapter. The adapter runs its own hotspot on an interface named `tether`. The car’s own Wi-Fi, `wlan0`, is never used or changed, so the package works on cars with and without factory Wi-Fi.

In Enhanced Phone Projection (EPP), choose **Projection Network → External adapter**. EPP then gives the adapter’s hotspot to the iPhone.

Download the zip from the latest [Release](https://github.com/pratyaksh123/HKG_Gen5W_Native_USB_WiFi/releases).

[Watch the wireless CarPlay setup tutorial for NEMESIS and the Gen5W USB Wi-Fi driver on YouTube](https://youtu.be/on3rTQREN5w). The video shows version 1.1.4 or earlier, which used **Built-in**. Choose **External adapter** now.

## USB adapter compatibility

**Check the USB ID before choosing an adapter.** The driver recognizes 17 IDs, including the Archer T3U Nano.

| TP-Link adapter | USB ID |
| --- | --- |
| Archer T3U | `2357:012d` |
| Archer T3U Nano | `2357:012e` |
| Archer T3U Plus V1 | `2357:0138` |
| Archer T4U V3 | `2357:0115` |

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
| Head unit | US Gen5W, with or without factory Wi-Fi. The build uses the US channel plan. |
| Platform | `tcc897x` and `tcc803x` |
| Kernel | `3.18.24-tcc` with an existing `/system/bin/hostapd`. The release string alone cannot guarantee module compatibility. |
| Package dependencies | `usb-handler` 1.17, `wireless.projection` 2.0.10 and `projection.carplay-aa` 1.0.25, or later |

**The `tether` version has not been tested in a vehicle yet.** Version 1.1.4, which used `wlan0`, was tested on a US Hyundai Santa Fe with a `tcc897x` head unit and an Archer T3U. There, wireless CarPlay plays music and navigation prompts through the car speakers, uses the car microphone for Siri, shows directions on the instrument cluster and reconnects after a vehicle restart.

## Installation

1. Park the vehicle. If `usbwifi.hotspot` is installed, unplug the Wi-Fi adapter, uninstall that package and reboot to clear the old driver.
2. In EPP, set **Projection Network → External adapter** (`projection_net=2`). Do this when updating from 1.1.4 or earlier too.
3. Extract the **USB installer ZIP** from [GitHub Releases](https://github.com/pratyaksh123/HKG_Gen5W_Native_USB_WiFi/releases) to a FAT32 USB stick. Keep the inner ZIP intact. The stick should contain these paths at its root.

   ```text
   NEMESIS.data
   packages/usbwifi.native.zip
   ```

4. Install through NEMESIS. Remove the installer stick, plug in the Wi-Fi adapter and reboot to load the driver. Reboot after driver updates too.
5. Open **Native USB Wi-Fi Driver for Gen5W** in NEMESIS. Confirm Realtek `tether` is present, it has an IPv4 address and the hotspot is published for CarPlay. For wireless CarPlay, pair the iPhone through the head unit’s wireless projection screen, then test music and Siri.

For logs, USB reconnection troubleshooting and removal instructions, see the [installation and troubleshooting guide](package_usbwifi_hotspot/native_wifi/README.md#install-and-verify).

## How it works

The package runs a WPA2 hotspot on the adapter and hands out addresses to the phones that join it. It then tells `projection.carplay-aa` the hotspot’s name and password, and CarPlay sends them to the iPhone.

```mermaid
flowchart TD
    USB["USB Wi-Fi adapter"] --> RTL["Realtek driver registers tether"]
    RTL --> OS["Linux link and IPv4 events"]
    OS --> Watch["wlan-watch wakes the service"]
    Watch --> Check{"Realtek owns tether?"}
    Check -->|No| Wait["Stop the hotspot and wait for the adapter"]
    Check -->|Yes| AP["tether-ap runs hostapd and DHCP"]
    AP --> Publish["Publish the hotspot in external-ap"]
    Publish --> New{"Adapter plugged back in?"}
    New -->|Yes| Session["Request a new iAP2 session"]
    New -->|No| Idle["Wait for the next change"]
    Session --> Idle
```

### Why `tether`

CarPlay treats only `wlan0` and `tether` as Wi-Fi. With any other name, music stays on the phone. `wlan0` belongs to the car: a unit with factory Wi-Fi uses it, and one without may have a stand-in for it. `tether` is the name `projection.carplay-aa` expects from an external adapter.

The [service](package_usbwifi_hotspot/native_wifi/service.sh) loads the Realtek driver, `88x2bu.ko`, with `ifname=tether`. If the car already has a `tether` of its own, the package leaves it alone and does not start.

### How the hotspot stays apart from the car’s

- It runs a copy of the car’s `hostapd` that keeps its list of connected phones in a file of its own.
- The [tether-ap helper](package_usbwifi_hotspot/native_wifi/tether-ap.c) answers DHCP on `tether` only, without opening UDP port 67, which the car’s own DHCP server may be using.
- It uses `192.168.193.0/24` and offers no internet connection, so the iPhone keeps using its cellular data.
- Its name and password are made on first start, are different on every head unit and stay the same after an update.

While the hotspot runs, its details are in `/data/nemesis/epp/external-ap`. The file is removed when the adapter is unplugged, when the hotspot or the service stops and when the package is uninstalled.

### How the watcher avoids missing a reconnect

An adapter can disappear and come back while the service is still starting the hotspot. By the time that finishes, checking for an interface named `tether` alone would make it look as though nothing happened.

The [wlan-watch helper](package_usbwifi_hotspot/native_wifi/wlan-watch.c) handles this with one Linux Netlink socket and two design choices.

- **Subscribe before checking.** The helper subscribes to link and IPv4 address changes before the first state check. It passes the open socket to the shell as file descriptor 3. While the shell is busy, the kernel queues notifications on that socket. Each time the service waits again, it uses the same subscription.
- **Read the current state after waking.** A notification tells the service when to look. The service checks Realtek ownership, the interface index (`ifindex`) and whether the hotspot is running. If the socket buffer overflows, the helper wakes the service to read those values again.

### Why the interface index matters

Linux can reuse the name `tether` after unplugging the adapter. The driver unregisters the old interface, and the new one gets a fresh index. The service remembers the last index. Here’s an example of what it sees during one session.

| Event | Interface index | Service response |
| --- | --- | --- |
| First connection | 5 | Start the hotspot, remember 5 and let normal pairing proceed. |
| More link notifications arrive | 5 | Keep the existing session. |
| Adapter returns before the service sees it disappear | 8 | Restart the hotspot, remember 8 and request a new iAP2 session. |

If the hotspot does not start, the service tries again after five seconds, and once a minute after four attempts. When idle, the watcher sleeps until the kernel reports a change and rechecks the hotspot every 30 seconds while it runs. If Netlink is unavailable, the service polls every five seconds.

## Updates

This fork builds only `usbwifi.native`. To update it, install the new native ZIP through NEMESIS and reboot. The original HKG dashboard and OTA channel apply only to the standalone package.

## Build from source

To build your own installer, run the following command from the repository root with Docker (Linux amd64 support), Bash, Python 3, curl and shasum installed.

```sh
sh package_usbwifi_hotspot/native_wifi/build.sh
```

The build creates `HKG_T3U_Tether.zip` in the repository root. The [native build guide](package_usbwifi_hotspot/native_wifi/README.md#build-and-test) covers tests and repackaging.

## Credits

Built on [GRT47’s HKG USB Wi-Fi project](https://github.com/GRT47/HKG_5W_USB_Wlan). Thanks to [@mohavved](https://github.com/xwtk/hmg_nemesis/issues/213#issuecomment-7666855550) for describing the native Wi-Fi approach and [@distantsoil](https://github.com/xwtk/hmg_nemesis/issues/213#issuecomment-7785074600) for helping diagnose the CarPlay transport issue in [NEMESIS issue #213](https://github.com/xwtk/hmg_nemesis/issues/213).
