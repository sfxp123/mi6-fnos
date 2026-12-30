#!/bin/sh
# 记录 Venus 设备占用与 CPU 前几名进程，用于判断影视转码是否走硬件
LOG=/tmp/hwmon.log
: > "$LOG"
while true; do
  TS=$(date +%H:%M:%S)
  H=$(lsof /dev/video0 /dev/video1 2>/dev/null | awk 'NR>1{printf "%s->%s ",$1,$9}')
  T=$(ps -eo pcpu,comm --sort=-pcpu 2>/dev/null | sed -n '2,4p' | tr '\n' ';')
  echo "[$TS] v4l2=[$H] top=[$T]" >> "$LOG"
  sleep 1
done
