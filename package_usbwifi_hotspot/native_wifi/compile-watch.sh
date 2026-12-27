#!/bin/sh
set -eu
cd /src
mksh /src/test.sh
cc() {
    arm-linux-gnueabi-gcc -march=armv7-a -mfloat-abi=soft -static -Os -s -Wall -Wextra -Werror "$@"
}
cc wlan-watch.c -o /tmp/wlan-watch
cc watch-test.c -o /tmp/watch-test
cc tether-ap.c -o /tmp/tether-ap
cc ap-test.c -o /tmp/ap-test
qemu-arm /tmp/watch-test
qemu-arm /tmp/ap-test
# Verify that mksh keeps the subscription across commands and redirections.
mkdir -p /system/bin
ln -s /bin/mksh /system/bin/sh
cat > /tmp/check.sh <<'END'
[ "$1" = --subscribed ] || exit 1
check() { [ ! -e /proc/self/fd/3 ]; }
check 3<&- || exit 1
qemu-arm /tmp/watch-test request-ip || exit 1
qemu-arm /tmp/wlan-watch 1 2 || exit 1
qemu-arm /tmp/wlan-watch 0 1
[ "$?" = 2 ] || exit 1
echo 'mksh socket inheritance passed'
END
qemu-arm /tmp/wlan-watch start /tmp/check.sh
# Missing socket must select the failure path instead of a tight loop.
rc=0
qemu-arm /tmp/wlan-watch 0 1 3<&- || rc=$?
[ "$rc" = 1 ]
cp /tmp/wlan-watch /tmp/tether-ap /out/
