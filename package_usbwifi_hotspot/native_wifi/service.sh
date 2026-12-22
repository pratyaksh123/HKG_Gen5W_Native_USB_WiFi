#!/system/bin/sh
case "$0" in */*) app=${0%/*} ;; *) app=. ;; esac
. "$app/wifi.sh"
exec >>"$app/wlan.log" 2>&1
say() { echo "$(date) $*"; log -t HKG-WLAN "$*"; }
nemap() { CLASSPATH="$jar" app_process /system/bin NemAp "$@"; }
ap_ready() { ip -4 addr show dev wlan0 2>/dev/null | grep -q 'inet '; }

setup() {
    preflight || return 1
    if [ ! -d /sys/module/88x2bu ]; then
        insmod "$modules/88x2bu.ko" ifname=wlan0 if2name=p2p%d rtw_country_code=US \
            rtw_power_mgnt=0 rtw_ips_mode=0 rtw_enusbss=0 rtw_en_napi=0 rtw_en_gro=0 || return 1
    fi
    if ! [ "$modules/bcmdhd.ko" -ef "$target" ]; then
        mount -o bind "$modules/bcmdhd.ko" "$target" || return 1
        [ "$modules/bcmdhd.ko" -ef "$target" ] || return 1
    fi
    say "Native USB Wi-Fi driver ready on $platform, waiting for wlan0"
}

project() {
    # A zero delay means block until the kernel reports a change.
    delay=0
    index=0
    if [ ! -d "$usb" ] || [ ! -f "$net/wlan0/ifindex" ]; then
        # Android's Wi-Fi HAL handles bcmdhd teardown when SoftAP stops.
        # Realtek procfs can appear after NEWLINK without another notification.
        # Keep checking until both entries are ready or both are gone.
        if [ -d "$net/wlan0" ] || [ -d "$usb" ]; then delay=1; fi
        current=
        return 0
    fi
    # Android property changes do not produce route notifications.
    delay=1
    read -r index < "$net/wlan0/ifindex" || return 1
    [ "$(getprop sys.boot_completed)" = 1 ] || return 0
    if [ "$(getprop persist.wifi.state)" != 3 ]; then
        if [ -z "$warned" ]; then say "Waiting for wireless.projection to set persist.wifi.state=3"; fi
        warned=1
        return 0
    fi
    if [ "$current" != "$index" ]; then
        say "USB wlan0 ifindex=$index, syncing the Android projection hotspot"
        nemap native || return 1
        current=$index
        attempts=0
        if ! ap_ready; then
            delay=5
            retry_at=$((SECONDS + delay))
            am broadcast -a com.daudio.app.PhoneProjection.Wireless.ACTION_WIRELESS_HOTSPOT_CONTINUES_POPUP_YES --ez done true
            return 0
        fi
    elif ! ap_ready; then
        # A burst of link changes must neither consume nor postpone retries.
        # After an address loss, give Android time to reassign it first.
        if [ -z "$retry_at" ]; then retry_at=$((SECONDS + 5)); fi
        delay=$((retry_at - SECONDS))
        [ "$delay" -gt 0 ] && return 0
        if [ "$attempts" -lt 3 ]; then
            attempts=$((attempts + 1))
            nemap up
            delay=5
            retry_at=$((SECONDS + delay))
        else
            if [ "$attempts" = 3 ]; then
                say "No IPv4 on wlan0 after three attempts. Check WifiService and hostapd logs."
                attempts=4
            fi
            delay=0
        fi
        return 0
    fi
    attempts=0
    retry_at=
    delay=0
    [ "$last_ready" != "$index" ] || return 0
    say "Android wlan0 has IPv4 (ifindex=$index)"
    if [ -n "$last_ready" ]; then
        say "Replug detected, requesting a new iAP2 session"
        am broadcast -a android.tcc.iap2.debug.trigger --ei comp 5 || return 1
    fi
    last_ready=$index
}

# Service entry point. Subscribe before checking state, including on a warm start.
watch="$app/bin/wlan-watch"
case "$1" in
    --subscribed)
        say "Listening for wlan0 link and IPv4 events"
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
    --fallback) ;;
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
    [ "$delay" -gt 0 ] || delay=5
    sleep "$delay"
done
