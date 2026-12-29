// Test-only wrappers. Every call below reaches the real Darwin *at/fd syscall
// on a real temporary folder; a few scenarios inject failures, short I/O,
// altered readback bytes or simulated root ownership (the fixture refuses to
// run as root and never touches live controller state). No production code
// links this file.
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

enum Scenario {
    SC_FRESH = 0,
    SC_MISSING = 1,
    SC_CORRUPT = 2,
    SC_TRAILING = 3,
    SC_SHORT = 4,
    SC_MODE = 5,
    SC_HARDLINK = 6,
    SC_SYMLINK = 7,
    SC_FIFO = 8,
    SC_DIRECTORY = 9,
    SC_FILE_UID = 10,
    SC_DIR_UID = 11,
    SC_DIR_MODE = 12,
    SC_PLAIN_DIRFD = 13,
    SC_IDENTITY = 14,
    SC_INVALID_OP = 15,
    SC_WRITE_SHORT = 16,
    SC_WRITE_PARTIAL = 17,
    SC_WRITE_ZERO = 18,
    SC_WRITE_INTR = 19,
    SC_FILE_SYNC_FAIL = 20,
    SC_DIR_SYNC_FAIL = 21,
    SC_CLOSE_FAIL = 22,
    SC_READBACK_CORRUPT = 23,
    SC_READBACK_FAIL = 24,
    SC_OPEN_FAIL = 25,
    SC_EXTRA_READ = 26,
    SC_READ_EIO = 27,
    SC_EXISTING_TRUSTED = 28,
    SC_EXISTING_INVALID = 29,
    SC_FRESH_FILE_UID = 30,
    SC_FRESH_IDENTITY = 31,
    SC_READ_CLOSE_FAIL = 32,
};

static int scenario = -1;
static int dir_fd = -1;
static int created_fd = -1;
static int read_fd = -1;
static int write_calls;
static int close_fail_injected;
static int read_fail_injected;
static int readback_active;

static int leaf_uid_scenario(void) {
    return scenario == SC_FILE_UID || scenario == SC_FRESH_FILE_UID;
}

static int identity_scenario(void) {
    return scenario == SC_IDENTITY || scenario == SC_FRESH_IDENTITY;
}

void fixture_select(int n) {
    assert(getuid() != 0 && geteuid() != 0);
    assert(n >= SC_FRESH && n <= SC_READ_CLOSE_FAIL);
    scenario = n;
}

int fixture_open_cwd(void) {
    assert(getuid() != 0 && geteuid() != 0);
    dir_fd = open(".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    assert(dir_fd >= 0);
    return dir_fd;
}

int fixture_open_plain(void) {
    int fd = open("not-a-dir", O_RDONLY | O_CLOEXEC);
    assert(fd >= 0);
    return fd;
}

int fixture_close_dir(int fd) { return close(fd); }

int fixture_openat(int d, const char *name, int flags, ...) {
    assert(d == dir_fd);
    assert(name != NULL && strcmp(name, "recovery.journal") == 0);
    assert(strchr(name, '/') == NULL);
    assert((flags & O_NOFOLLOW) != 0 && (flags & O_CLOEXEC) != 0);
    assert((flags & O_TRUNC) == 0 && (flags & O_RDWR) == 0);
    if ((flags & O_CREAT) != 0) {
        va_list ap;
        va_start(ap, flags);
        int mode = va_arg(ap, int);
        va_end(ap);
        assert(mode == 0600);
        assert((flags & O_EXCL) != 0 && (flags & O_ACCMODE) == O_WRONLY);
        if (scenario == SC_OPEN_FAIL) {
            errno = EIO;
            return -1;
        }
        int fd = openat(d, name, flags, mode);
        if (fd < 0) { return fd; }
        created_fd = fd;
        return fd;
    }
    assert((flags & O_ACCMODE) == O_RDONLY && (flags & O_NONBLOCK) != 0);
    int fd = openat(d, name, flags);
    if (fd >= 0) {
        read_fd = fd;
        if (created_fd >= 0) { readback_active = 1; }
    }
    return fd;
}

int fixture_close(int fd) {
    int closed = close(fd);
    if (scenario == SC_CLOSE_FAIL && fd == created_fd && !close_fail_injected) {
        close_fail_injected = 1;
        errno = EIO;
        return -1;
    }
    if (scenario == SC_READ_CLOSE_FAIL && fd == read_fd && !close_fail_injected) {
        close_fail_injected = 1;
        errno = EIO;
        return -1;
    }
    return closed;
}

ssize_t fixture_read(int fd, void *buf, size_t n) {
    if (scenario == SC_READ_EIO) {
        errno = EIO;
        return -1;
    }
    if ((scenario == SC_READBACK_CORRUPT || scenario == SC_READBACK_FAIL)
        && readback_active && !read_fail_injected) {
        read_fail_injected = 1;
        if (scenario == SC_READBACK_FAIL) {
            errno = EIO;
            return -1;
        }
        ssize_t r = read(fd, buf, n);
        if (r > 0) { ((unsigned char *)buf)[0] ^= 1u; }
        return r;
    }
    if (scenario == SC_EXTRA_READ && n == 1 && !read_fail_injected) {
        read_fail_injected = 1;
        ((unsigned char *)buf)[0] = 0u;
        return 1;
    }
    return read(fd, buf, n);
}

ssize_t fixture_write(int fd, const void *buf, size_t n) {
    if (scenario == SC_WRITE_PARTIAL) {
        if (write_calls == 0 && n > 10) {
            write_calls = 1;
            return write(fd, buf, 10);
        }
        if (write_calls == 1) {
            write_calls = 2;
            errno = EIO;
            return -1;
        }
    }
    if (scenario == SC_WRITE_ZERO && write_calls == 0) {
        write_calls = 1;
        return 0;
    }
    if (scenario == SC_WRITE_INTR && write_calls == 0) {
        write_calls = 1;
        errno = EINTR;
        return -1;
    }
    if (scenario == SC_WRITE_SHORT && n > 7) {
        return write(fd, buf, 7);
    }
    return write(fd, buf, n);
}

int fixture_fstat(int fd, struct stat *st) {
    int r = fstat(fd, st);
    if (r != 0) { return r; }
    if (scenario == SC_DIR_UID && fd == dir_fd) {
        st->st_uid = (uint16_t)getuid();
    } else if (leaf_uid_scenario() && fd != dir_fd) {
        st->st_uid = (uint16_t)getuid();
    } else {
        // The real temporary directory is user-owned; present it as root-owned
        // for storage-policy cases. Negative UID scenarios keep the real UID.
        st->st_uid = 0;
        st->st_gid = 0;
    }
    return r;
}

int fixture_fstatat(int d, const char *name, struct stat *st, int flags) {
    assert(d == dir_fd);
    assert(name != NULL && strcmp(name, "recovery.journal") == 0);
    assert(flags == AT_SYMLINK_NOFOLLOW);
    int r = fstatat(d, name, st, flags);
    if (r != 0) { return r; }
    if (leaf_uid_scenario()) {
        st->st_uid = (uint16_t)getuid();
    } else {
        st->st_uid = 0;
    }
    st->st_gid = 0;
    if (identity_scenario()) { st->st_ino += 1; }
    return r;
}

int fixture_fsync(int fd) {
    if (scenario == SC_DIR_SYNC_FAIL && fd == dir_fd) {
        errno = EIO;
        return -1;
    }
    return fsync(fd);
}

int fixture_fcntl(int fd, int cmd, ...) {
    va_list ap;
    va_start(ap, cmd);
    int arg = va_arg(ap, int);
    va_end(ap);
    assert(cmd == F_FULLFSYNC && arg == 0);
    if (scenario == SC_FILE_SYNC_FAIL) {
        errno = EIO;
        return -1;
    }
    return fcntl(fd, cmd, arg);
}
