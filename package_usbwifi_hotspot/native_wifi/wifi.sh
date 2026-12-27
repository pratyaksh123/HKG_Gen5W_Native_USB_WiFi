#!/system/bin/sh
# Shared preflight for installation, service and uninstall.
platform=$(getprop ro.board.platform)
read -r kernel < /proc/sys/kernel/osrelease
# CarPlay takes only wlan0 and tether for Wi-Fi. wlan0 stays the car's, with or without factory Wi-Fi.
dev=tether
net=/sys/class/net
usb=/proc/net/rtl88x2bu/$dev
subnet=192.168.193 # also in tether-ap.c
hostapd=/system/bin/hostapd
work=/data/misc/wifi/usbwifi
external=/data/nemesis/epp/external-ap
preinstall=0
app=${app:-.}
modules=$app/modules/$platform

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

preflight() {
    case "$platform" in
        tcc897x|tcc803x) ;;
        *) preflight_error 31 "Unsupported platform $platform"; return $? ;;
    esac
    [ "$kernel" = 3.18.24-tcc ] || { preflight_error 32 "Unsupported kernel $kernel"; return $?; }
    [ -f "$hostapd" ] || { preflight_error 33 "Missing $hostapd"; return $?; }
}

case "$0" in *wifi.sh) preinstall=1; preflight || exit $?; exit 0 ;; esac
