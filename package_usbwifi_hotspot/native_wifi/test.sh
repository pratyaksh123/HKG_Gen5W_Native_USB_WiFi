#!/bin/bash
# Exercise the actual shell functions with synthetic sysfs and Android commands.
set -e
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'stop_ap 2>/dev/null || :; rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p sys/class/net/wlan0 sys/module/bcmdhd proc/sys/kernel system/bin data/misc/wifi data/nemesis/epp bin
echo 3.18.24-tcc > proc/sys/kernel/osrelease
mkdir proc/sys/kernel/random
echo 0123abcd-4567-4890-abcd-ef0123456789 > proc/sys/kernel/random/uuid
soc=tcc897x
getprop() { if [ "$1" = ro.board.platform ]; then echo "$soc"; fi; }
log() { :; }
insmod() { echo "insmod $*" >> calls; mkdir -p sys/module/88x2bu/parameters; echo tether > sys/module/88x2bu/parameters/ifname; }
am() { echo "am $*" >> calls; }
ip() { echo "ip $*" >> calls; }
chown() { :; }
sleep() { command sleep 0.3; }
# Runs until it is killed, except on a channel the adapter refuses
cat > bin/tether-ap <<'END'
#!/bin/sh
if [ "$1" = copy ]; then cp "$2" "$3"; exit; fi
. ./refuse
if grep -q "^channel=$refuse" "$4"; then exit 1; fi
if [ "$refuse" = all ]; then exit 1; fi
trap 'rm -f data/nemesis/epp/external-ap; exit 1' TERM
while :; do sleep 0.05; done
END
chmod +x bin/tether-ap
echo refuse=none > refuse
# Strip entry points and remap the read-only device paths into this fixture.
remap='s@/sys/class/@./sys/class/@g;s@/sys/module/@./sys/module/@g;s@/proc/\([^[]\)@./proc/\1@g;s@/data/@./data/@g;s@/storage/@./storage/@g;s@/mnt/@./mnt/@g;s@/system/bin/h@./system/bin/h@g'
sed -e 's|^app=.*|app=.|' -e '/^case "\$0"/d' -e "$remap" "$OLDPWD/wifi.sh" > fixture.sh
sed -n '/^say()/,/^# Service entry point/p' "$OLDPWD/service.sh" | sed "$remap" >> fixture.sh
. ./fixture.sh
mkdir -p storage/usb0/packages
touch storage/usb0/packages/usbwifi.native.zip
preinstall=1
rc=0
preflight || rc=$?
[ "$rc" = 33 ]
grep -q 'preflight 33:' storage/usb0/usbwifi-preinstall.log
preinstall=0
echo stock > system/bin/hostapd
platform=unknown
if preflight; then exit 1; else [ "$?" = 31 ]; fi
platform=tcc803x
preflight
kernel=wrong
if preflight; then exit 1; else [ "$?" = 32 ]; fi
kernel=3.18.24-tcc
platform=tcc897x
# A tether of the car's own, and a driver that is already in use under another name
mkdir "$net/tether"
if setup; then exit 1; fi
rmdir "$net/tether"
mkdir -p sys/module/88x2bu/parameters
for name in wlan0 rtwlan%d; do
    echo "$name" > sys/module/88x2bu/parameters/ifname
    if setup; then exit 1; fi
done
[ ! -e calls ]
rm -r sys/module/88x2bu
# The car's own Wi-Fi is there and stays as it is.
echo stale > "$external"
setup
grep -q 'tcc897x/88x2bu.ko ifname=tether if2name=usbwifi%d .*rtw_country_code=US' calls
[ ! -e "$external" ]
[ "$ssid $psk" = "Gen5W-USB-0123 4890abcdef0123456789" ]
echo ffffffff-ffff-4fff-bfff-ffffffffffff > proc/sys/kernel/random/uuid
credentials
[ "$ssid $psk" = "Gen5W-USB-0123 4890abcdef0123456789" ]
project
[ "$delay" = 0 ] && [ "$index" = 0 ] && [ -z "$ap" ] || exit 1
# Driver first, then unplug before sysfs is ready.
mkdir -p "$usb"
project
[ "$delay" = 1 ]
rmdir "$usb"
project
[ "$delay" = 0 ]
# NEWLINK first. No further event is guaranteed when procfs appears.
mkdir "$net/tether"
echo 5 > "$net/tether/ifindex"
project
[ "$delay" = 1 ] && [ -z "$ap" ] || exit 1
mkdir "$usb"
project
[ "$delay" = 30 ] && ap_running || exit 1
grep -q '^channel=149$' "$work/hostapd.conf"
[ "$(cat "$external")" = "connection=tether
hotspot=Gen5W-USB-0123
password=4890abcdef0123456789" ]
[ "$(ls -l "$external" | cut -c1-10)" = -rw------- ]
grep -q 'ip addr add 192.168.193.1/24 .*dev tether' calls
grep -q 'ip rule add to 192.168.193.0/24 lookup main pref 9900' calls
# More events for the same interface change nothing.
first=$ap
project
project
[ "$ap" = "$first" ] && [ "$delay" = 30 ] || exit 1
# hostapd ends: the hotspot comes back, but not in a tight loop.
kill "$ap"
wait "$ap" 2>/dev/null || :
[ ! -e "$external" ]
project
[ "$delay" -gt 0 ] || exit 1
if ap_running; then exit 1; fi
retry_at=0
project
ap_running
[ "$ap" != "$first" ] && [ -e "$external" ] || exit 1
if grep -q iap2 calls; then exit 1; fi
# Unplug, then replug on a channel plan without 5 GHz.
rmdir "$usb"
mv "$net/tether" detached
project
[ "$delay" = 0 ] && [ -z "$ap" ] && [ ! -e "$external" ] || exit 1
echo refuse=149 > refuse
mkdir "$usb"
mv detached "$net/tether"
echo 8 > "$net/tether/ifindex"
project
ap_running
grep -q '^channel=6$' "$work/hostapd.conf"
# The phone is asked to come back once projection.carplay-aa has had time to see the hotspot.
[ "$delay" -gt 5 ] && [ "$delay" -le 15 ] || exit 1
if grep -q iap2 calls; then exit 1; fi
nudge_at=0
project
project
[ "$delay" = 30 ]
[ "$(grep -c 'iap2.debug.trigger --ei comp 5' calls)" -eq 1 ]
# Fast replug: the service sees a new ifindex without observing absence.
first=$ap
echo 11 > "$net/tether/ifindex"
project
[ "$ap" != "$first" ] && ap_running || exit 1
nudge_at=0
project
[ "$(grep -c 'iap2.debug.trigger --ei comp 5' calls)" -eq 2 ]
# A hotspot that never starts is tried less often.
echo refuse=all > refuse
echo 14 > "$net/tether/ifindex"
for wait in 5 5 5 60; do
    retry_at=0
    project
    [ "$delay" -gt $((wait - 4)) ] && [ "$delay" -le "$wait" ] || exit 1
    [ ! -e "$external" ]
done
# No projection package: nothing to publish.
echo refuse=none > refuse
rmdir data/nemesis/epp
retry_at=0
project
ap_running
[ ! -e data/nemesis/epp ]
stop_ap
# The car's own Wi-Fi was never named, touched or unloaded.
if grep -E 'wlan0|bcmdhd|p2p' calls "$work/hostapd.conf"; then exit 1; fi
[ -d sys/class/net/wlan0 ] && [ -d sys/module/bcmdhd ] || exit 1
# Removing the package, which an update does too, leaves only the name and password.
sed -e '/^case "\$0"/d;/^\. "\$app/d' -e "$remap" "$OLDPWD/remove.sh" > remove.sh
mkdir -p data/nemesis/epp
echo stale > "$external"
(. ./remove.sh) > /dev/null
[ ! -e "$external" ] && [ "$(ls "$work")" = network ] || exit 1
rmdir data/nemesis/epp
# The status screen asks for External adapter until it is chosen.
sed -e '/^case "\$0"/d;/^\. "\$app/d' -e "$remap" "$OLDPWD/status.sh" > status.sh
mkdir -p data/nemesis/epp
for choice in none missing 0 1 2; do
    case "$choice" in
        none) ;;
        missing) echo tbt=1 > data/nemesis/epp/settings ;;
        *) echo "projection_net=$choice" > data/nemesis/epp/settings ;;
    esac
    (. ./status.sh) > status 2>&1 || :
    grep -q 'Realtek tether present' status
    case "$choice" in none|2) expect=0 ;; *) expect=1 ;; esac
    [ "$(grep -c 'to External adapter' status)" = "$expect" ]
done
echo "Native Wi-Fi service tests passed"
