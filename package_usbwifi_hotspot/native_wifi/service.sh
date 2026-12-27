#!/system/bin/sh
case "$0" in */*) app=${0%/*} ;; *) app=. ;; esac
. "$app/wifi.sh"
exec >>"$app/wlan.log" 2>&1
say() { echo "$(date) $*"; log -t HKG-WLAN "$*"; }

# The hotspot's name and passphrase, made once. CarPlay gives them to the phone.
credentials() {
    ssid= psk=
    if [ -f "$work/network" ]; then { read -r ssid; read -r psk; } < "$work/network"; fi
    [ ${#psk} -ne 20 ] || return 0
    read -r psk < /proc/sys/kernel/random/uuid || return 1
    psk=${psk//-/}
    ssid=Gen5W-USB-${psk:0:4}
    psk=${psk:12:20}
    (umask 077; { echo "$ssid"; echo "$psk"; } > "$work/network.tmp") && mv "$work/network.tmp" "$work/network"
}

setup() {
    preflight || return 1
    if [ ! -d /sys/module/88x2bu ]; then
        if [ -e "$net/$dev" ]; then say "The car has a $dev of its own, leaving it alone"; return 1; fi
        insmod "$modules/88x2bu.ko" ifname=$dev if2name=usbwifi%d rtw_country_code=US \
            rtw_power_mgnt=0 rtw_ips_mode=0 rtw_enusbss=0 rtw_en_napi=0 rtw_en_gro=0 || return 1
    fi
    # An earlier version's or another package's driver stays loaded until the head unit reboots.
    read -r name < /sys/module/88x2bu/parameters/ifname
    if [ "$name" != $dev ]; then say "88x2bu is still loaded as $name. Reboot to change it"; return 1; fi
    # Left over when the service was killed
    for process in /proc/[0-9]*; do
        if [ "$process/exe" -ef "$work/hostapd" ]; then kill "${process#/proc/}"; fi
    done
    rm -f "$external"
    mkdir -p "$work/ctrl"
    "$app/bin/tether-ap" copy "$hostapd" "$work/hostapd" && credentials || return 1
    dd if=/dev/urandom of="$work/entropy" bs=256 count=1 2>/dev/null
    say "USB Wi-Fi driver ready on $platform, waiting for $dev"
}

ap_running() { [ -n "$ap" ] && kill -0 "$ap" 2>/dev/null; }

stop_ap() {
    if ap_running; then kill "$ap"; fi
    [ -z "$ap" ] || wait "$ap" 2>/dev/null || :
    ap=
}

start_ap() {
    # 5 GHz where the driver allows it, else 2.4 GHz
    for band in "a 149" "g 6"; do
        {
            echo "interface=$dev"
            echo "driver=nl80211"
            echo "ctrl_interface=$work/ctrl"
            echo "ssid=$ssid"
            echo "hw_mode=${band% *}"
            echo "channel=${band#* }"
            echo "ieee80211n=1"
            echo "wpa=2"
            echo "rsn_pairwise=CCMP"
            echo "wpa_passphrase=$psk"
        } > "$work/hostapd.conf"
        # hostapd becomes the wifi user before it reads these
        chown 1010:1010 "$work" "$work/ctrl" "$work/entropy" "$work/hostapd.conf"
        chmod 600 "$work/hostapd.conf"
        "$app/bin/tether-ap" run "$work/hostapd" "$work/entropy" "$work/hostapd.conf" 3<&- &
        ap=$!
        sleep 3
        if ap_running; then break; fi
        stop_ap
    done
    [ -n "$ap" ] || return 1
    ip -4 addr flush dev $dev
    ip addr add $subnet.1/24 broadcast $subnet.255 dev $dev || return 1
    # Ahead of Android's rules, which send every address to the modem
    ip rule del to $subnet.0/24 lookup main pref 9900 2>/dev/null
    ip rule add to $subnet.0/24 lookup main pref 9900
    # projection.carplay-aa hands this to the phone. tether-ap removes it when the hotspot ends.
    if [ -d "${external%/*}" ]; then
        (umask 077; { echo "connection=$dev"; echo "hotspot=$ssid"; echo "password=$psk"; } > "$external.tmp") &&
            mv "$external.tmp" "$external"
    fi
    say "Hotspot $ssid on $dev, ${band% *} channel ${band#* }"
}

project() {
    # A zero delay means block until the kernel reports a change.
    delay=0
    index=0
    if [ ! -d "$usb" ] || [ ! -f "$net/$dev/ifindex" ]; then
        # Realtek procfs can appear after NEWLINK without another notification.
        # Keep checking until both entries are ready or both are gone.
        if [ -d "$net/$dev" ] || [ -d "$usb" ]; then delay=1; fi
        stop_ap
        return 0
    fi
    read -r index < "$net/$dev/ifindex" || return 1
    if [ "$current" != "$index" ]; then
        stop_ap
        attempts=0
        retry_at=0
        if [ -n "$current" ]; then replug=1; fi
        current=$index
    fi
    if ! ap_running; then
        # A burst of link changes must neither consume nor postpone retries.
        delay=$((retry_at - SECONDS))
        [ "$delay" -le 0 ] || return 0
        delay=0
        attempts=$((attempts + 1))
        if ! start_ap; then
            stop_ap
            say "The hotspot did not start, attempt $attempts"
        fi
        if [ "$attempts" -lt 4 ]; then retry_at=$((SECONDS + 5)); else retry_at=$((SECONDS + 60)); fi
        # projection.carplay-aa looks at external-ap every 10 seconds
        nudge_at=$((SECONDS + 15))
        if ! ap_running; then delay=$((retry_at - SECONDS)); return 0; fi
    fi
    # hostapd can end without a link change
    delay=30
    [ -n "$replug" ] || return 0
    if [ "$nudge_at" -gt "$SECONDS" ]; then delay=$((nudge_at - SECONDS)); return 0; fi
    replug=
    say "Replug detected, requesting a new iAP2 session"
    am broadcast -a android.tcc.iap2.debug.trigger --ei comp 5
}

# Service entry point. Subscribe before checking state, including on a warm start.
watch="$app/bin/wlan-watch"
case "$1" in
    --subscribed)
        credentials
        say "Listening for $dev link and IPv4 events"
        while :; do
            # Keep the socket private to this shell and the blocking waiter.
            project 3<&- || delay=5
            "$watch" "$index" "$delay"
            case $? in
                0|2) ;; # change or retry deadline
                *) break ;;
            esac
        done
        exec 3<&-
        ;;
    --fallback) credentials ;;
    *)
        setup || { say "Setup failed, check preflight and kernel logs"; sleep 60; exit 1; }
        if [ -x "$watch" ]; then exec "$watch" start "$0"; fi
        ;;
esac

# Some vendor images may block route multicast. Keep the adapter usable.
say "Netlink unavailable, falling back to periodic checks"
while :; do
    project || delay=5
    # Without Netlink, keep polling even when there's no pending work.
    if [ "$delay" -le 0 ] || [ "$delay" -gt 5 ]; then delay=5; fi
    sleep "$delay"
done
