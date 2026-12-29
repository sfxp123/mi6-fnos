#!/usr/bin/env python3
"""用 bootimg.py 的解析逻辑，替换 kernel 并保留原 ramdisk/cmdline 重打包 boot v0 镜像"""
import struct, sys
sys.path.insert(0, '/Users/licy/Documents/Trae-CN/temp_20261220_01/work')
import bootimg

orig, newkernel, out = sys.argv[1], sys.argv[2], sys.argv[3]
newk = open(newkernel, 'rb').read()
b = bootimg.parse(orig)
ps = b['ps']
data = b['data']
koff = ps
roff = bootimg.off(data, ps, b['ks'], koff + b['ks'])
ramdisk = data[roff:roff + b['rs']]

# boot v0 的 header 占满第一个 page（4096），必须整页保留
hdr = bytearray(data[:ps])
# kernel_size 在偏移 8；ramdisk_size 在偏移 16（保持原 ramdisk 大小，无需改）
struct.pack_into('<I', hdr, 8, len(newk))

def pad(x):
    r = len(x) % ps
    return x + b'\0' * ((ps - r) % ps) if r else x

blob = bytes(hdr) + pad(newk) + pad(ramdisk)
open(out, 'wb').write(blob)
print("wrote %s (%d bytes) kernel=%d ramdisk=%d" % (out, len(blob), len(newk), len(ramdisk)))
