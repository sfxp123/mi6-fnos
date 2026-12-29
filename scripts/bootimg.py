#!/usr/bin/env python3
"""极简 Android boot.img(v0) 拆包/重打包工具（小米6 专用）"""
import struct, sys, os

MAGIC = b"ANDROID!"

def parse(path):
    with open(path, "rb") as f:
        data = f.read()
    assert data[:8] == MAGIC, "not android boot img"
    (ks, ka, rs, ra, ss, sa, ta, ps, hv, osv) = struct.unpack("<10I", data[8:48])
    name = data[48:64].split(b"\0")[0].decode("utf8", "replace")
    cmdline = data[64:576].split(b"\0")[0].decode("utf8", "replace")
    extra = data[608:1632].split(b"\0")[0].decode("utf8", "replace")
    return dict(data=data, ks=ks, ka=ka, rs=rs, ra=ra, ss=ss, sa=sa,
                ta=ta, ps=ps, hv=hv, osv=osv, name=name,
                cmdline=cmdline, extra=extra)

def off(data, ps, size, at):
    o = at
    o = (o + ps - 1) // ps * ps
    return o

def unpack(img, outdir):
    b = parse(img)
    ps = b["ps"]
    data = b["data"]
    koff = ps
    roff = off(data, ps, b["ks"], koff + b["ks"])
    soff = off(data, ps, b["rs"], roff + b["rs"])
    os.makedirs(outdir, exist_ok=True)
    open(os.path.join(outdir, "kernel"), "wb").write(data[koff:koff + b["ks"]])
    open(os.path.join(outdir, "ramdisk"), "wb").write(data[roff:roff + b["rs"]])
    if b["ss"]:
        open(os.path.join(outdir, "second"), "wb").write(data[soff:soff + b["ss"]])
    print("page_size=%d kernel=%d ramdisk=%d second=%d hdrver=%d" %
          (ps, b["ks"], b["rs"], b["ss"], b["hv"]))
    print("name=%s" % b["name"])
    print("cmdline=%s" % b["cmdline"])
    if b["extra"]:
        print("extra=%s" % b["extra"])
    print("koff=%d roff=%d soff=%d" % (koff, roff, soff))

def repack(orig, ramdisk, out, cmdline=None):
    b = parse(orig)
    ps = b["ps"]
    data = b["data"]
    koff = ps
    roff = off(data, ps, b["ks"], koff + b["ks"])
    kernel = data[koff:koff + b["ks"]]
    second = b""
    if b["ss"]:
        soff = off(data, ps, b["rs"], roff + b["rs"])
        second = data[soff:soff + b["ss"]]
    rd = open(ramdisk, "rb").read()

    hdr = bytearray(data[:1632])
    struct.pack_into("<I", hdr, 16, len(rd))
    if cmdline is not None:
        c = cmdline.encode()[:511] + b"\0"
        hdr[64:576] = c.ljust(512, b"\0")

    def pad(x):
        r = len(x) % ps
        return x + b"\0" * ((ps - r) % ps) if r else x

    blob = bytes(hdr) + pad(kernel) + pad(rd)
    if second:
        blob += pad(second)
    with open(out, "wb") as f:
        f.write(blob)
    print("wrote %s (%d bytes) kernel=%d ramdisk=%d" % (out, len(blob), len(kernel), len(rd)))

if __name__ == "__main__":
    if sys.argv[1] == "unpack":
        unpack(sys.argv[2], sys.argv[3])
    elif sys.argv[1] == "repack":
        cl = sys.argv[5] if len(sys.argv) > 5 else None
        repack(sys.argv[2], sys.argv[3], sys.argv[4], cl)
