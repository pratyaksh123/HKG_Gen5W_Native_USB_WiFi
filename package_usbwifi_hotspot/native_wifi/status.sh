#!/system/bin/sh
case "$0" in */*) app=${0%/*} ;; *) app=. ;; esac
. "$app/wifi.sh"
epp=/data/nemesis/epp/settings
if [ -f "$epp" ] && ! grep -q '^projection_net=2$' "$epp"; then
    echo "Set Projection Network to External adapter: Enhanced Phone Projection's settings in NEMESIS Manager"
fi
echo "$platform $kernel"
if [ -d "$usb" ]; then echo "Realtek $dev present"; else echo "Waiting for Realtek $dev"; fi
if [ -f "$external" ]; then echo "Hotspot published for CarPlay"; else echo "Hotspot not published for CarPlay"; fi
grep '^88x2bu ' /proc/modules
ip -4 addr show dev $dev
