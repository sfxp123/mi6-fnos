#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <pwd.h>
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <sys/xattr.h>
#include <unistd.h>

/*
 * fnOS "trim ACL" compatibility shim for vanilla kernels.
 *  - maps system.trim_* xattrs to user.trim_* (btrfs/ext4 support user.*)
 *  - emulates the magic faccessat() dirfds used by libtrimacl/libnperm
 */

/* Layout built by libnperm.so trim_access for magic dirfd -0x5452 (-21586). */
struct trim_access_req {
    const char *path;      /* +0  */
    int32_t type;          /* +8  */
    uint32_t uid;          /* +12 */
    uint32_t extra;        /* +16 */
    uint32_t pad;          /* +20 */
    const void *group_ptr; /* +24 */
};

/* struct trim_get_trimacl_xattr_t (see include/linux/trimvfs.h) */
struct trim_get_xattr_req {
    const char *filename; /* +0  */
    void *buffer;         /* +8  */
    size_t buffer_size;   /* +16 */
    int fd;               /* +24 */
    unsigned flags;       /* +28 */
};

#define MAGIC_DIRFD_SUPPORT   (-21582) /* is_support_trimacl */
#define MAGIC_DIRFD_GETPERM   (-21579) /* trim_get_perm */
#define MAGIC_DIRFD_MAYDEL    (-21577) /* trim_may_delete */
#define MAGIC_DIRFD_GETACL    (-21576) /* __trimacl_get_file_all */
#define MAGIC_DIRFD_GETMODE   (-21575) /* get_posix_mode */
#define MAGIC_DIRFD_ACCESS    (-21586) /* trim_access */

#define TRIM_ACL_XATTR   "user.trim_acl"
#define TRIM_FLAGS_XATTR "user.trim_flags"

static void shim_log(const char *fmt, ...) {
    static int enabled = -1;
    if (enabled == -1) {
        enabled = (getenv("TRIM_ACL_SHIM_LOG") != NULL) ? 1 : 0;
    }
    if (!enabled) return;
    FILE *f = fopen("/tmp/trim_acl_shim.log", "a");
    if (!f) return;
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fputc('\n', f);
    fclose(f);
}

static const char *translate_name(const char *name, char *buf, size_t buflen) {
    if (!name) return name;
    if (strncmp(name, "system.trim", 11) == 0) {
        snprintf(buf, buflen, "user.%s", name + 7);
        return buf;
    }
    return name;
}

/* ---------- xattr namespace translation ---------- */

ssize_t getxattr(const char *path, const char *name, void *value, size_t size) {
    char nb[256];
    return (ssize_t)syscall(SYS_getxattr, path, translate_name(name, nb, sizeof(nb)), value, size);
}
ssize_t lgetxattr(const char *path, const char *name, void *value, size_t size) {
    char nb[256];
    return (ssize_t)syscall(SYS_lgetxattr, path, translate_name(name, nb, sizeof(nb)), value, size);
}
ssize_t fgetxattr(int fd, const char *name, void *value, size_t size) {
    char nb[256];
    return (ssize_t)syscall(SYS_fgetxattr, fd, translate_name(name, nb, sizeof(nb)), value, size);
}
int setxattr(const char *path, const char *name, const void *value, size_t size, int flags) {
    char nb[256];
    return (int)syscall(SYS_setxattr, path, translate_name(name, nb, sizeof(nb)), value, size, flags);
}
int lsetxattr(const char *path, const char *name, const void *value, size_t size, int flags) {
    char nb[256];
    return (int)syscall(SYS_lsetxattr, path, translate_name(name, nb, sizeof(nb)), value, size, flags);
}
int fsetxattr(int fd, const char *name, const void *value, size_t size, int flags) {
    char nb[256];
    return (int)syscall(SYS_fsetxattr, fd, translate_name(name, nb, sizeof(nb)), value, size, flags);
}
int removexattr(const char *path, const char *name) {
    char nb[256];
    return (int)syscall(SYS_removexattr, path, translate_name(name, nb, sizeof(nb)));
}
int lremovexattr(const char *path, const char *name) {
    char nb[256];
    return (int)syscall(SYS_lremovexattr, path, translate_name(name, nb, sizeof(nb)));
}
int fremovexattr(int fd, const char *name) {
    char nb[256];
    return (int)syscall(SYS_fremovexattr, fd, translate_name(name, nb, sizeof(nb)));
}

/* ---------- trim_access emulation (uid based) ---------- */

/* trim_acl xattr layout: 4-byte header (a_version u16, a_unused u16),
 * then 20-byte packed entries: e_tag u16 (bits: 1=allow,2=deny,4=user,8=group,0x10=everyone,...),
 * e_unused1 u16, e_perm u32, e_inherit u16, e_unused2 u16, e_id u32, e_level u32. */
#define TRIM_XATTR_TAG_IS_DENY  0x0002u
#define TRIM_XATTR_TAG_IS_ALLOW 0x0001u
#define TRIM_XATTR_TAG_ID_USER   0x0004u

static uint16_t rd16(const unsigned char *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t rd32(const unsigned char *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

/* returns: 0 allowed, -1 denied, -2 no matching entry / no acl */
static int acl_check(const char *path, uint32_t uid, int mode) {
    unsigned char buf[65536];
    ssize_t n = (ssize_t)syscall(SYS_getxattr, path, TRIM_ACL_XATTR, buf, sizeof(buf));
    if (n < 4) return -2;
    int count = (int)((n - 4) / 20);
    for (int i = 0; i < count; i++) {
        const unsigned char *e = buf + 4 + i * 20;
        uint16_t tag = rd16(e);
        uint32_t perm = rd32(e + 4);
        uint32_t id = rd32(e + 12);
        if ((tag & TRIM_XATTR_TAG_ID_USER) && id == uid) {
            if ((tag & TRIM_XATTR_TAG_IS_DENY) && ((perm & (uint32_t)mode) == (uint32_t)mode || mode == 0)) return -1;
            if ((tag & TRIM_XATTR_TAG_IS_ALLOW) && (mode == 0 || (perm & (uint32_t)mode) == (uint32_t)mode)) return 0;
        }
    }
    return -2;
}

static int check_access_as_uid(uint32_t uid, const char *path, int mode) {
    struct stat st;
    if (!path) { errno = EFAULT; return -1; }
    if (stat(path, &st) != 0) return -1;
    if (mode == 0) return 0;

    int acl = acl_check(path, uid, mode);
    if (acl == 0) return 0;
    if (acl == -1) { errno = EACCES; return -1; }

    int real_mode = mode;
    if (S_ISDIR(st.st_mode) && (real_mode & W_OK)) real_mode |= X_OK;

    char pwbuf[1024];
    struct passwd pw, *pwres = NULL;
    gid_t base_gid = uid;
    if (getpwuid_r(uid, &pw, pwbuf, sizeof(pwbuf), &pwres) == 0 && pwres) {
        base_gid = pw.pw_gid;
    }

    /* Fast path: caller is already the requested uid and mode fits POSIX */
    if (uid == (uint32_t)geteuid()) {
        long rc = syscall(SYS_faccessat2, AT_FDCWD, path, real_mode, 0);
        if (rc == 0) return 0;
        return -1;
    }

    gid_t groups[128];
    int ng = 0;
    if (pwres) {
        int n = 128;
        if (getgrouplist(pw.pw_name, base_gid, groups, &n) != -1) {
            ng = n;
        } else {
            ng = 128;
        }
    }
    if (ng <= 0) { groups[0] = base_gid; ng = 1; }

    pid_t pid = fork();
    if (pid < 0) return -1;
    if (pid == 0) {
        syscall(SYS_setgroups, (size_t)ng, groups);
        syscall(SYS_setresgid, (gid_t)base_gid, (gid_t)base_gid, (gid_t)base_gid);
        syscall(SYS_setresuid, (uid_t)uid, (uid_t)uid, (uid_t)uid);
        long rc = syscall(SYS_faccessat2, AT_FDCWD, path, real_mode, 0);
        if (rc == 0) _exit(0);
        int e = errno;
        _exit(e > 0 && e < 120 ? e : 1);
    }

    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    if (WIFEXITED(status) && WEXITSTATUS(status) == 0) return 0;
    int err = WIFEXITED(status) ? WEXITSTATUS(status) : EACCES;
    errno = err > 0 ? err : EACCES;
    return -1;
}

static ssize_t raw_getacl(const struct trim_get_xattr_req *req, void *buf, size_t size) {
    if (req->filename) {
        ssize_t r = (ssize_t)syscall(SYS_lgetxattr, req->filename, TRIM_ACL_XATTR, buf, size);
        if (r < 0 && errno == ENOTSUP) r = (ssize_t)syscall(SYS_getxattr, req->filename, TRIM_ACL_XATTR, buf, size);
        return r;
    }
    if (req->fd >= 0) return (ssize_t)syscall(SYS_fgetxattr, req->fd, TRIM_ACL_XATTR, buf, size);
    errno = EINVAL;
    return -1;
}

static int handle_get_trimacl_xattr(const struct trim_get_xattr_req *req) {
    if (!req) { errno = EFAULT; return -1; }
    ssize_t sz = raw_getacl(req, NULL, 0);
    if (sz <= 0) {
        shim_log("getacl miss fn=%s sz=%zd errno=%d", req->filename ? req->filename : "(fd)", sz, errno);
        return -1; /* errno preserved (ENODATA lets caller treat as "no ACL") */
    }
    if (!req->buffer || req->buffer_size == 0) return (int)sz;
    size_t want = req->buffer_size < (size_t)sz ? req->buffer_size : (size_t)sz;
    ssize_t n = raw_getacl(req, req->buffer, want);
    shim_log("getacl fn=%s size=%zu got=%zd", req->filename ? req->filename : "(fd)", want, n);
    if (n < 0) return -1;
    return (int)n;
}

int faccessat(int dirfd, const char *pathname, int mode, int flag) {
    if (dirfd <= -21000 && dirfd >= -22000) {
        switch (dirfd) {
        case MAGIC_DIRFD_ACCESS: {
            const struct trim_access_req *req = (const struct trim_access_req *)pathname;
            if (!req) { errno = EFAULT; return -1; }
            return check_access_as_uid(req->uid, req->path, mode);
        }
        case MAGIC_DIRFD_SUPPORT: {
            struct stat st;
            if (stat(pathname, &st) == 0) return 0;
            return -1;
        }
        case MAGIC_DIRFD_GETMODE: {
            struct stat st;
            if (stat(pathname, &st) != 0) return -1;
            return (int)(st.st_mode & 07777);
        }
        case MAGIC_DIRFD_GETACL: {
            return handle_get_trimacl_xattr((const struct trim_get_xattr_req *)pathname);
        }
        default:
            shim_log("unhandled magic dirfd=%d path=%p mode=%d flag=%d", dirfd, (const void *)pathname, mode, flag);
            errno = ENOSYS;
            return -1;
        }
    }
    long rc = syscall(SYS_faccessat2, dirfd, pathname, mode, flag);
    if (rc < 0) {
        errno = (int)(-rc);
        return -1;
    }
    return 0;
}
