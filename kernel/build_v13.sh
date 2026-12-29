#!/bin/bash
set -e
cd /tmp/k618/work
G=/Users/licy/Downloads/k618-src/.git

echo "[1/7] restoring missing tracked files from git objects"
git --git-dir=$G ls-tree -r --name-only HEAD > /tmp/k618/tracked-files.txt
restored=0
while IFS= read -r f; do
    if [ ! -e "$f" ]; then
        mkdir -p "$(dirname "$f")"
        git --git-dir=$G show "HEAD:$f" > "$f"
        restored=$((restored+1))
    fi
done < /tmp/k618/tracked-files.txt
echo "restored $restored missing files"

echo "[2/7] clean sagit dts extra nodes, keep only venus okay"
python3 - <<'PYEOF'
import re
d="/tmp/k618/work/arch/arm64/boot/dts/qcom/msm8998-xiaomi-sagit.dts"
t=open(d).read()
t=re.sub(r"\t\twatchdog@17817000 \{[^}]*\};\n","",t)
assert "watchdog@17817000" not in t
assert "&venus {" in t
open(d,"w").write(t)
PYEOF

echo "[3/7] apply R7 config + overrides"
cp /Users/licy/Downloads/k618-r7.config .config
make ARCH=arm64 olddefconfig > /tmp/k618/v13-olddef.log 2>&1
CFG="scripts/config --file .config"
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-mi6-618"/' .config
$CFG --disable CONFIG_LOCALVERSION_AUTO
for s in PSTORE PSTORE_RAM PSTORE_CONSOLE PSTORE_PMSG PSTORE_BLK PSTORE_FTRACE; do $CFG -d $s; done
$CFG --enable CONFIG_EXT4_FS
for s in USB_LIBCOMPOSITE USB_CONFIGFS USB_F_ECM USB_CONFIGFS_ECM USB_F_NCM USB_CONFIGFS_NCM USB_F_ACM USB_CONFIGFS_ACM USB_F_RNDIS USB_CONFIGFS_RNDIS QCOM_WDT WATCHDOG_HANDLE_BOOT_ENABLED; do $CFG --enable CONFIG_$s; done
$CFG --module CONFIG_VIDEO_QCOM_VENUS --module CONFIG_VIDEO_QCOM_CAMSS
make ARCH=arm64 olddefconfig >> /tmp/k618/v13-olddef.log 2>&1
sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-mi6-618"/' .config
grep -E '^CONFIG_LOCALVERSION|^CONFIG_EXT4_FS=|^CONFIG_PSTORE|^CONFIG_USB_CONFIGFS_ECM=|^CONFIG_VIDEO_QCOM_VENUS=' .config
echo "kernelrelease=$(make ARCH=arm64 -s kernelrelease)"
rm -rf /tmp/k618/out13
mkdir -p /tmp/k618/out13

echo "[4/7] build Image.gz dtbs"
make ARCH=arm64 -j4 Image.gz dtbs > /tmp/k618/v13-img.log 2>&1
echo "img rc=$?"

echo "[5/7] build modules"
make ARCH=arm64 -j4 modules > /tmp/k618/v13-mod.log 2>&1
echo "mod rc=$?"

echo "[6/7] modules_install"
rm -rf /tmp/k618/mods13
make ARCH=arm64 modules_install INSTALL_MOD_PATH=/tmp/k618/mods13 > /tmp/k618/v13-modinst.log 2>&1
(cd /tmp/k618/mods13 && tar -czf /tmp/k618/out13/modules.tar.gz lib/modules)
mkdir -p /Users/licy/Downloads/k618-v13
cp arch/arm64/boot/Image.gz arch/arm64/boot/dts/qcom/msm8998-xiaomi-sagit.dtb /tmp/k618/out13/modules.tar.gz /Users/licy/Downloads/k618-v13/
nm -n vmlinux > /Users/licy/Downloads/k618-v13/System.map
make ARCH=arm64 -s kernelrelease > /Users/licy/Downloads/k618-v13/kernelrelease.txt

echo "[7/7] DONE"
echo OK > /tmp/k618/v13.done
