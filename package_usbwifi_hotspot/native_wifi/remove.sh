#!/system/bin/sh
case "$0" in */*) app=${0%/*} ;; *) app=. ;; esac
. "$app/wifi.sh"
# The service has stopped, and its hotspot with it. Leave the live USB driver to the next reboot.
rm -f "$external"
ip rule del to $subnet.0/24 lookup main pref 9900 2>/dev/null
# This runs before an update too: keep the hotspot's name and password, so that phones find it again
for file in "$work"/*; do
    if [ "$file" != "$work/network" ]; then rm -rf "$file"; fi
done
rm -f /data/misc/wifi/usb_sta.list
echo "Reboot to unload the USB Wi-Fi driver"
