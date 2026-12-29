#!/bin/bash
cd /tmp/k618/work || exit 1
echo "vmlinux after : $(md5sum vmlinux | awk '{print $1}')"
echo "vmlinux before: $(awk '{print $1}' /tmp/k618/vmlinux.before)"
strings vmlinux | grep "Linux version 6.18" | head -1
awk -F'\t' '{print $2" "$1" "$3}' /tmp/k618/Module.symvers.before-athdbg | sort > /tmp/k618/sv.b
awk -F'\t' '{print $2" "$1" "$3}' Module.symvers | sort > /tmp/k618/sv.a
echo "=== changed symbol count by exporter module:"
comm -13 /tmp/k618/sv.b /tmp/k618/sv.a > /tmp/k618/sv.onlynew
comm -23 /tmp/k618/sv.b /tmp/k618/sv.a > /tmp/k618/sv.onlyold
cat /tmp/k618/sv.onlynew /tmp/k618/sv.onlyold | awk '{print $NF}' | sort | uniq -c | sort -rn | head
echo "=== vmlinux-exported symbol changes (must be 0):"
grep -E ' vmlinux$' /tmp/k618/sv.onlynew /tmp/k618/sv.onlyold | wc -l
echo "=== sample:"
grep -E ' vmlinux$' /tmp/k618/sv.onlynew /tmp/k618/sv.onlyold | head -5
