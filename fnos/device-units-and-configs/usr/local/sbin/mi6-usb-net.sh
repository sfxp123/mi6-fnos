#!/bin/sh
# Route default traffic over the USB-ECM link to the host Mac and use public DNS.
GW=10.55.0.166
IF=usb0
for i in $(seq 1 40); do
  ip -4 addr show dev "$IF" 2>/dev/null | grep -q "10.55.0.1" && break
  sleep 1
done
ip link set "$IF" up 2>/dev/null
ip route replace default via "$GW" dev "$IF" 2>/dev/null
printf "nameserver 223.5.5.5\nnameserver 1.1.1.1\n" > /run/NetworkManager/resolv.conf 2>/dev/null || {
  mkdir -p /run/NetworkManager
  printf "nameserver 223.5.5.5\nnameserver 1.1.1.1\n" > /run/NetworkManager/resolv.conf
}
