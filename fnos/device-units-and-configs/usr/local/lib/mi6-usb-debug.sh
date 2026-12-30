#!/bin/sh
IP=/usr/sbin/ip
[ -x "$IP" ] || IP=$(command -v ip)
$IP link set lo up 2>/dev/null
echo 7 4 1 7 > /proc/sys/kernel/printk 2>/dev/null
echo 0 > /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null
/usr/local/lib/mi6-busybox telnetd -b 0.0.0.0:2324 -l /bin/bash 2>/dev/null
/usr/local/lib/mi6-busybox telnetd -b :: -p 2325 -l /bin/bash 2>/dev/null
while true; do
    IFACES=$(ls /sys/class/net 2>/dev/null | grep -E '^(usb|enx)' | tr '\n' ' ')
    FIRST=""
    for n in $IFACES; do
        echo 0 > /proc/sys/net/ipv6/conf/$n/disable_ipv6 2>/dev/null
        $IP link set "$n" up 2>/dev/null
        if [ -z "$FIRST" ]; then FIRST="$n"; fi
    done
    if [ -n "$FIRST" ]; then
        echo 0 > /proc/sys/net/ipv6/conf/$FIRST/dad_transmits 2>/dev/null
        $IP addr replace 10.55.0.1/24 dev "$FIRST" 2>/dev/null
        $IP addr replace 169.254.10.1/16 dev "$FIRST" 2>/dev/null
        $IP -6 addr replace fe80::6:ff:fe00:1/64 dev "$FIRST" 2>/dev/null
    fi
    sleep 2
done
