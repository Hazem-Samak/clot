// Popover only. Main-thread POSIX bridge for a single empty, per-user
// interruption marker. The Blood caller decides when to create or retire it.
// No settings, targets, timestamps or process IDs are stored here.
#import <Foundation/Foundation.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

extern const char *clot_history_path(void);
static const char marker[] = "review.pending";
static int directory = -1, entry = -1, panel = -1;

// Resolve only the app folder under the existing Application Support directory.
// Keep directory descriptors across the modal dialog and recheck the paths.
static int reviewDirectory(bool create) {
    const char *path = clot_history_path();
    if (!path || *path != '/') return -1;
    char parent[PATH_MAX];
    if (strlcpy(parent, path, sizeof(parent)) >= sizeof(parent)) return -1;
    char *tail = strrchr(parent, '/');
    if (!tail || strcmp(tail, "/history.bin")) return -1;
    *tail = 0;
    char *name = strrchr(parent, '/');
    if (!name || name == parent || !name[1] || name[1] == '.') return -1;
    *name++ = 0;
    const int flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC;
    int root = open(parent, flags);
    if (root < 0) return -1;
    int fd = -1;
    struct stat st, support;
    // Bind ownership to the user’s Application Support folder, as in History.
    if (fstat(root, &support) || !support.st_uid || (support.st_mode & 0022)) goto done;
    if (create) {
        if (mkdirat(root, name, 0700) && errno != EEXIST) goto done;
        if (fsync(root)) goto done;
    }
    fd = openat(root, name, flags);
    if (fd < 0) {
        if (!create && errno == ENOENT) fd = -2;
    } else if (fstat(fd, &st) || st.st_uid != support.st_uid || (st.st_mode & 0022)) {
        close(fd);
        fd = -1;
    }
done:
    if (close(root)) {
        if (fd >= 0) close(fd);
        return -1;
    }
    return fd;
}

// Fail closed on any lookup error except a positively missing folder/entry.
int32_t clot_review_pending(void) {
    if (directory >= 0) return 1;
    int fd = reviewDirectory(false);
    if (fd < 0) return fd == -2 ? 0 : 1;
    struct stat st;
    bool absent = fstatat(fd, marker, &st, AT_SYMLINK_NOFOLLOW) && errno == ENOENT;
    return close(fd) || !absent;
}

static bool sameNode(struct stat a, struct stat b) {
    return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

static bool validMarker(struct stat st) {
    struct stat parent;
    return !fstat(directory, &parent) && S_ISREG(st.st_mode) && (st.st_mode & 07777) == 0600 &&
        st.st_uid == parent.st_uid && st.st_nlink == 1 && st.st_size == 0;
}

static bool stillHeld(void) {
    if (directory < 0 || entry < 0) return false;
    int current = reviewDirectory(false);
    if (current < 0) return false;
    struct stat a, b, opened, named;
    bool same = !fstat(directory, &a) && !fstat(current, &b) && sameNode(a, b);
    return !close(current) && same && !fstat(entry, &opened) && validMarker(opened) &&
        !fstatat(directory, marker, &named, AT_SYMLINK_NOFOLLOW) && validMarker(named) &&
        sameNode(opened, named);
}

int32_t clot_review_finish(int32_t clear) {
    bool removed = clear == 1 && stillHeld() && !unlinkat(directory, marker, 0) && !fsync(directory);
    if (entry >= 0 && close(entry)) removed = false;
    if (directory >= 0 && close(directory)) removed = false;
    if (panel >= 0 && close(panel)) removed = false;
    directory = entry = panel = -1;
    return removed;
}

static bool holdMarker(bool create) {
    directory = reviewDirectory(create);
    if (directory < 0) return false;
    int flags = O_NONBLOCK | O_CLOEXEC | O_EXLOCK | O_NOFOLLOW;
    if (create) {
        entry = openat(directory, marker, flags | O_CREAT | O_EXCL | O_WRONLY, 0600);
        if (entry < 0 || fcntl(entry, F_FULLFSYNC, 0) || fsync(directory)) return false;
    } else {
        struct stat st;
        if (fstatat(directory, marker, &st, AT_SYMLINK_NOFOLLOW) || !validMarker(st)) return false;
        entry = openat(directory, marker, flags | O_RDONLY);
        struct stat actual;
        if (entry < 0 || fstat(entry, &actual) || !sameNode(actual, st)) return false;
    }
    return stillHeld();
}

int32_t clot_review_begin(void) {
    if (directory >= 0) return 0;
    if (holdMarker(true)) return 1;
    return clot_review_finish(0);
}

static int reservePanel(const char *path) {
    if (!path || *path != '/') return -1;
    int fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_EXLOCK | O_NONBLOCK);
    if (fd < 0) return -1;
    struct stat st;
    if (!fstat(fd, &st) && S_ISREG(st.st_mode) && (st.st_mode & 0111)) return fd;
    close(fd);
    return -1;
}

// An interrupted parent can leave a live child. Take the child's same-bundle
// executable lock before allowing acknowledgment. A different copy can still
// have a different executable; this is never proof of controller ownership.
static int32_t reserveReview(const char *path) {
    if (directory >= 0) return 0;
    panel = reservePanel(path);
    if (panel >= 0 && holdMarker(false)) return 1;
    return clot_review_finish(0);
}

int32_t clot_review_reserve(void) {
    @autoreleasepool {
        NSString *folder = NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
        return reserveReview([folder stringByAppendingPathComponent:@"ClotLimit"].fileSystemRepresentation);
    }
}
