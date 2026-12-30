#!/bin/bash
# fnOS trim ACL 兼容 shim 安装脚本（在小米6 fnOS 设备上以 root 执行）
#
#   bash install.sh            # 安装（幂等，可重复执行）
#   bash install.sh --rollback # 回退：删除 drop-in、还原 service-setup
#
# 原理：fnOS 的 ACL 依赖 system.trim_acl xattr + 魔术 dirfd 的 faccessat 协议，
# 主线内核只支持 user.*，shim 把 system.trim* 翻译成 user.trim*，并在用户态
# 模拟 -21586/-21582/-21576/-21575 等魔术 dirfd 语义。
set -e

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
SHIM=/usr/trim/lib/libtrim_acl_shim.so
BACKUP=/opt/shim-backup-$(date +%Y%m%d)

# 链接 libtrimacl/libnperm、需要做 ACL 判定或落盘的服务
UNITS="trim_main trim_app_center trim_upload filestor_service backup_service
dlcenter eventlogger_service finder_service imagesrv multiple-downloads share_service
sysinfo_service sysrestore trim_open_gateway trim_sharelink mediasrv smbd"

# 应用进程（由 app-center 的 service-setup 启动，不走 systemd drop-in）
APP_SETUPS="/var/apps/trim.photos/cmd/service-setup /var/apps/trim.media/cmd/service-setup"

rollback() {
  echo "== 回退 =="
  for u in $UNITS; do
    rm -f "/etc/systemd/system/$u.service.d/trimacl-compat.conf"
    rmdir "/etc/systemd/system/$u.service.d" 2>/dev/null || true
  done
  for f in $APP_SETUPS; do
    b="$BACKUP/apps/$(basename "$(dirname "$(dirname "$f")")")-$(basename "$f")"
    [ -f "$b" ] && cp -a "$b" "$f" && echo "restored $f"
  done
  systemctl daemon-reload
  echo "已完成回退（shim 文件保留在 $SHIM，可手动删除）"
  exit 0
}
[ "$1" = "--rollback" ] && rollback

[ "$(id -u)" = "0" ] || { echo "需要 root"; exit 1; }

echo "== 1. 安装 shim =="
if [ -f "$SRC_DIR/dist/libtrim_acl_shim.so" ] && [ ! -f "$SHIM" ]; then
  cp "$SRC_DIR/dist/libtrim_acl_shim.so" "$SHIM"
elif [ -f "$SRC_DIR/dist/libtrim_acl_shim.so" ]; then
  # 已有安装则仅在版本不同时覆盖（保留旧版备份）
  if ! cmp -s "$SRC_DIR/dist/libtrim_acl_shim.so" "$SHIM"; then
    mkdir -p "$BACKUP"
    cp -a "$SHIM" "$BACKUP/libtrim_acl_shim.so.old" || true
    cp "$SRC_DIR/dist/libtrim_acl_shim.so" "$SHIM"
  fi
fi
[ -f "$SHIM" ] || { echo "缺少 $SHIM，请先执行 build.sh 或放入 dist/"; exit 1; }
chmod 755 "$SHIM"
md5sum "$SHIM"

echo "== 2. 写入 systemd drop-in =="
for u in $UNITS; do
  d="/etc/systemd/system/$u.service.d"
  mkdir -p "$d"
  printf '[Service]\nEnvironment=LD_PRELOAD=%s\n' "$SHIM" > "$d/trimacl-compat.conf"
done

echo "== 3. 给两个 App 的启动脚本注入 LD_PRELOAD =="
mkdir -p "$BACKUP/apps"
for f in $APP_SETUPS; do
  [ -f "$f" ] || continue
  tag="$(basename "$(dirname "$(dirname "$f")")")-$(basename "$f")"
  [ -f "$BACKUP/apps/$tag" ] || cp -a "$f" "$BACKUP/apps/$tag"
  if ! grep -q 'libtrim_acl_shim' "$f"; then
    sed -i "/^SERVICE_COMMAND=/i export LD_PRELOAD=$SHIM\n" "$f"
  fi
  grep -n 'LD_PRELOAD' "$f" | head -2
done

echo "== 4. 重启服务 =="
systemctl daemon-reload
for u in trim_main trim_app_center trim_upload filestor_service mediasrv smbd; do
  systemctl restart "$u" 2>/dev/null && echo "restarted $u" || true
done

echo "== 5. 自检 =="
for u in trim_main trim_app_center mediasrv; do
  pid=$(systemctl show -p MainPID --value "$u" 2>/dev/null)
  [ -n "$pid" ] && [ "$pid" != "0" ] && \
    echo "$u pid=$pid preload=$(tr '\0' '\n' < /proc/$pid/environ 2>/dev/null | grep -c '^LD_PRELOAD=') maps=$(grep -cs libtrim_acl_shim /proc/$pid/maps 2>/dev/null)"
done
echo "完成。备份位于 $BACKUP"
