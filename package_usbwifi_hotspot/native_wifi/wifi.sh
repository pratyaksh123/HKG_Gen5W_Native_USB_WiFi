#!/system/bin/sh
# Shared preflight for installation, service and uninstall.
platform=$(getprop ro.board.platform)
read -r kernel < /proc/sys/kernel/osrelease
target=/system/wifi/bcmdhd.ko
net=/sys/class/net
usb=/proc/net/rtl88x2bu/wlan0
preinstall=0
app=${app:-.}
modules=$app/modules/$platform
jar=
for root in /data/nemesis/apps /data/nemesis/packages /oem_data/nemesis/apps; do
    if [ -f "$root/wireless.projection/bin/nemap.jar" ]; then
        jar=$root/wireless.projection/bin/nemap.jar
        break
    fi
done

preflight_error() {
    echo "usbwifi.native preflight $1: $2"
    log -t HKG-WLAN "preflight $1: $2" 2>/dev/null || :
    if [ "$preinstall" = 1 ]; then
        for volume in /storage/usb0 /mnt/media_rw/usb0; do
            if [ -f "$volume/packages/usbwifi.native.zip" ]; then
                echo "preflight $1: $2 ($platform $kernel)" >> "$volume/usbwifi-preinstall.log" && break
            fi
        done
    fi
    return "$1"
}

check_platform() {
    case "$platform" in
        tcc897x|tcc803x) ;;
        *) preflight_error 31 "Unsupported platform $platform"; return $? ;;
    esac
    [ "$kernel" = 3.18.24-tcc ] || { preflight_error 32 "Unsupported kernel $kernel"; return $?; }
    [ -f "$target" ] || { preflight_error 33 "Missing $target"; return $?; }
}

native_driver_loaded() {
    # Both platforms share these 88x2bu srcversions (1.0.0–1.1.0 and 1.1.1–1.1.4).
    # The previous module can remain loaded until the head unit reboots.
    loaded_src=
    if [ -r /sys/module/88x2bu/srcversion ]; then
        read -r loaded_src < /sys/module/88x2bu/srcversion || loaded_src=
    fi
    case "$loaded_src" in
        0DD24EA99E3843FD9961F61|9C73295CF23391D1A8233B6) return 0 ;;
    esac
    # Other native builds can identify themselves by the exported HAL helper.
    grep -F ' hkg_is_usb_wifi [88x2bu]' /proc/kallsyms >/dev/null
}

preflight() {
    check_platform || return $?
    [ -f "$jar" ] || { preflight_error 34 "Missing wireless.projection helper"; return $?; }
    if [ -d "$net/wlan0" ] && [ ! -d "$usb" ]; then
        preflight_error 35 "wlan0 already in use, leaving it alone"; return $?
    fi
    if [ -d /sys/module/88x2bu ] && ! native_driver_loaded; then
        preflight_error 36 "Unknown 88x2bu srcversion=${loaded_src:-unavailable}. Reboot before installing."; return $?
    fi
    if [ -d /sys/module/bcmdhd ] && [ ! -d /sys/module/88x2bu/holders/bcmdhd ]; then
        preflight_error 37 "Stock bcmdhd already loaded, leaving it alone"; return $?
    fi
    if grep -q " $target " /proc/mounts && ! [ "$modules/bcmdhd.ko" -ef "$target" ]; then
        preflight_error 38 "Another mount already owns $target"; return $?
    fi
}

case "$0" in *wifi.sh) preinstall=1; preflight || exit $?; exit 0 ;; esac
