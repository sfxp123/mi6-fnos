-- 修复 fnOS「没有存储空间」：把已有 /vol1 登记为存储空间
-- 适用：trim 1.2.1011，/vol1 为 ext4（或任意已挂载文件系统），UUID 对应块设备
-- 执行：sudo -u postgres psql -d trim -f fix-vol1-mount.sql
-- 然后：sudo systemctl restart sysinfo_service
--
-- 执行前请先备份：
--   sudo -u postgres pg_dump -d trim -f /tmp/trim-backup.sql
--
-- 注意：uuid 必须与 /vol1 实际文件系统 UUID 一致：
--   blkid -s UUID -o value /dev/loop0     （当前设备为 59250566-d061-498f-bec4-986ae6d387c6）

INSERT INTO mount (id, uuid, comment, warn_frsize, stripe_cache_size, pool_type, state)
VALUES (1, '59250566-d061-498f-bec4-986ae6d387c6', '存储空间1', 10, 4096, 0, 0)
ON CONFLICT (id) DO NOTHING;

SELECT id, uuid, comment, pool_type, state FROM mount;
