#!/bin/bash
# 在设备上（aarch64，系统自带 gcc）编译 trim ACL 兼容 shim。
# 注意：不要在 macOS 本地编译，头文件 / 结构体定义会冲突。
#
# 用法：设备上执行  bash build.sh
set -e

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="${OUT:-/tmp/libtrim_acl_shim.so}"

gcc -shared -fPIC -O2 -Wall -o "$OUT" "$SRC_DIR/src/trim_acl_shim.c"
strip "$OUT" 2>/dev/null || true
chmod 755 "$OUT"
ls -la "$OUT"
md5sum "$OUT"
