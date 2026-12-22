#!/bin/bash
# Exercise the actual shell functions with synthetic sysfs and Android commands.
set -e
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p sys/class/net proc/sys/kernel system/wifi data/nemesis/apps/wireless.projection/bin
touch proc/mounts system/wifi/bcmdhd.ko data/nemesis/apps/wireless.projection/bin/nemap.jar
echo 3.18.24-tcc > proc/sys/kernel/osrelease
soc=tcc897x
getprop() {
    case "$1" in
        ro.board.platform) echo "$soc" ;;
        sys.boot_completed) echo "${booted:-1}" ;;
        persist.wifi.state) echo "${wifi_state:-3}" ;;
    esac
}
log() { :; }
insmod() { echo "$*" >> calls; }
mount() { ln -f "$3" "$4"; }
rmmod() { echo "remove $*" >> calls; }
am() { echo "$*" >> calls; }
ip() { if [ -f ready ]; then echo "inet 192.168.0.1/24"; fi; }
app_process() { echo "$*" >> calls; }
# Strip entry points and remap the read-only device paths into this fixture.
sed -e 's|^app=.*|app=.|' -e 's@/sys/class/@./sys/class/@g;s@/sys/module/@./sys/module/@g;s@/proc/@./proc/@g;s@/data/@./data/@g;s@/oem_data/@./oem_data/@g;s@/storage/@./storage/@g;s@/mnt/@./mnt/@g;s@/system/@./system/@g' \
    -e '/^case "\$0"/d' "$OLDPWD/wifi.sh" > fixture.sh
sed -n '/^say()/,/^# Service entry point/p' "$OLDPWD/service.sh" | sed 's@/sys/class/@./sys/class/@g;s@/sys/module/@./sys/module/@g' >> fixture.sh
. ./fixture.sh
mkdir -p "$modules"
touch "$modules/bcmdhd.ko"
mkdir -p storage/usb0/packages
touch storage/usb0/packages/usbwifi.native.zip
preinstall=1
jar_saved=$jar
jar=
rc=0
preflight || rc=$?
[ "$rc" = 34 ]
grep -q 'preflight 34:' storage/usb0/usbwifi-preinstall.log
preinstall=0
jar=$jar_saved
platform=unknown
if preflight; then exit 1; else [ "$?" = 31 ]; fi
platform=tcc803x
preflight
kernel=wrong
if preflight; then exit 1; fi
kernel=3.18.24-tcc
platform=tcc897x
mkdir -p sys/module/bcmdhd
if setup; then exit 1; fi
rmdir sys/module/bcmdhd
mkdir -p sys/module/88x2bu
touch proc/kallsyms
if preflight; then exit 1; else [ "$?" = 36 ]; fi
echo UNKNOWN > sys/module/88x2bu/srcversion
if setup; then exit 1; fi
for fingerprint in 0DD24EA99E3843FD9961F61 9C73295CF23391D1A8233B6; do
    echo "$fingerprint" > sys/module/88x2bu/srcversion
    preflight
done
rm sys/module/88x2bu/srcversion
echo '00000000 T hkg_is_usb_wifi [88x2bu]' > proc/kallsyms
preflight
rmdir sys/module/88x2bu
echo "dev $target ext4 rw 0 0" > proc/mounts
if setup; then exit 1; fi
: > proc/mounts
mkdir "$net/wlan0"
if setup; then exit 1; fi
rmdir "$net/wlan0"
[ ! -e calls ]
setup
grep -q 'tcc897x/88x2bu.ko ifname=wlan0 .*rtw_country_code=US' calls
project
[ "$delay" = 0 ] && [ "$index" = 0 ] || exit 1
[ "$(wc -l < calls)" -eq 1 ]
# Driver first, then unplug before sysfs is ready.
mkdir -p "$usb"
project
[ "$delay" = 1 ]
rmdir "$usb"
project
[ "$delay" = 0 ]
# NEWLINK first. No further event is guaranteed when procfs appears.
mkdir "$net/wlan0"
echo 5 > "$net/wlan0/ifindex"
project
[ "$delay" = 1 ]
project
[ "$delay" = 1 ]
[ "$(wc -l < calls)" -eq 1 ]
mkdir "$usb"
booted=0
project
[ "$delay" = 1 ]
booted=1
wifi_state=0
project
[ "$delay" = 1 ]
[ "$(wc -l < calls)" -eq 1 ]
wifi_state=3
project
[ "$delay" = 5 ]
project
grep -q 'NemAp native' calls
grep -q 'HOTSPOT_CONTINUES_POPUP_YES --ez done true' calls
if grep -q 'NemAp up' calls; then exit 1; fi
for attempt in 1 2 3 4; do
    SECONDS=$((SECONDS + 6))
    project
    if [ "$attempt" -le 3 ]; then [ "$delay" = 5 ]; fi
done
[ "$(grep -c 'NemAp up' calls)" -eq 3 ]
[ "$delay" = 0 ]
# A late IPv4 event after retries should still be processed immediately.
touch ready
project
[ "$last_ready" = 5 ]
[ "$delay" = 0 ]
project
if grep -q iap2 calls; then exit 1; fi
mv ready lost
project
[ "$delay" -gt 0 ]
mv lost ready
project
[ "$delay" = 0 ]
if grep -q iap2 calls; then exit 1; fi
mkdir -p sys/module/88x2bu/holders/bcmdhd
rmdir "$usb"
mv "$net/wlan0" detached
project
[ "$delay" = 0 ]
[ -z "$current" ]
[ "$last_ready" = 5 ]
if grep -q 'remove bcmdhd' calls; then exit 1; fi
mkdir "$usb"
mv detached "$net/wlan0"
echo 8 > "$net/wlan0/ifindex"
# Address may already be present when a queued NEWLINK is handled.
project
[ "$last_ready" = 8 ]
[ "$delay" = 0 ]
project
project
[ "$(grep -c 'iap2.debug.trigger --ei comp 5' calls)" -eq 1 ]
[ "$(grep -c 'NemAp native' calls)" -eq 2 ]
# Fast replug: the service sees a new ifindex without observing absence.
mv ready lost
echo 11 > "$net/wlan0/ifindex"
project
[ "$current" = 11 ]
[ "$last_ready" = 8 ]
[ "$delay" -gt 0 ]
[ "$(grep -c 'NemAp native' calls)" -eq 3 ]
[ "$(grep -c 'iap2.debug.trigger --ei comp 5' calls)" -eq 1 ]
mv lost ready
project
project
[ "$last_ready" = 11 ]
[ "$(grep -c 'iap2.debug.trigger --ei comp 5' calls)" -eq 2 ]
echo "Native Wi-Fi service tests passed"
