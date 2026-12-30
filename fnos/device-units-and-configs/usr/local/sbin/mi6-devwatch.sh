#!/bin/sh
# 为 nspawn 容器补齐内核新出现的块设备节点（容器内 udev 因 /sys 只读不可用）
# 目标磁盘名由宿主启动脚本写入 /etc/mi6-fnos-disk；没有该文件时按 20GB 容量探测
TARGET_SIZE=41943040

disk_name() {
    if [ -s /etc/mi6-fnos-disk ]; then
        cat /etc/mi6-fnos-disk
        return
    fi
    for s in /sys/block/sd*; do
        case "${s##*/}" in
            *[0-9]) continue ;;
        esac
        sz=$(timeout 0.5 cat "$s/size" 2>/dev/null) || continue
        if [ "$sz" = "$TARGET_SIZE" ]; then
            echo "${s##*/}"
            return
        fi
    done
}

mkdir -p /dev
while :; do
    d=$(disk_name)
    if [ -n "$d" ] && [ -d "/sys/block/$d" ]; then
        for p in /sys/class/block/"$d"*; do
            n=${p##*/}
            [ -e "/dev/$n" ] && continue
            mm=$(timeout 1 cat "$p/dev" 2>/dev/null) || continue
            [ -n "$mm" ] || continue
            if mknod "/dev/$n" b "${mm%%:*}" "${mm#*:}" 2>/dev/null; then
                chmod 660 "/dev/$n" 2>/dev/null
                chgrp disk "/dev/$n" 2>/dev/null
            fi
        done
    fi
    sleep 1
done
