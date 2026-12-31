// The real bridge in a private temporary directory. Re-exec to model both
// orphaned reviews and a second app instance; never open user settings.
#include <assert.h>
#include <spawn.h>
#include <sys/wait.h>
#include <stdlib.h>
#include <stdio.h>
#include "review_file.m"

extern char **environ;
static char history[PATH_MAX];
const char *clot_history_path(void) { return history; }

static void launch(const char *exe, const char *mode) {
    pid_t pid;
    char *args[] = {(char *)exe, (char *)mode, NULL};
    assert(posix_spawn(&pid, exe, NULL, NULL, args, environ) == 0);
    int status;
    assert(waitpid(pid, &status, 0) == pid && WIFEXITED(status) && !WEXITSTATUS(status));
}

static void emptyFile(const char *path, int mode) {
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL, mode);
    assert(fd >= 0 && close(fd) == 0);
}

int main(int argc, char **argv) {
    assert(getuid() && geteuid());
    umask(0077);
    char exe[PATH_MAX], tmp[PATH_MAX];
    assert(realpath(argv[0], exe));
    if (argc == 1) {
        assert(strlcpy(tmp, NSTemporaryDirectory().fileSystemRepresentation, sizeof(tmp)) < sizeof(tmp));
        assert(strlcat(tmp, "clot-review.XXXXXX", sizeof(tmp)) < sizeof(tmp));
        assert(mkdtemp(tmp) && !chdir(tmp));
    }
    assert(getcwd(history, sizeof(history)));
    assert(strlcat(history, "/app/history.bin", sizeof(history)) < sizeof(history));
    if (argc == 2) {
        if (!strcmp(argv[1], "crash")) {
            assert(clot_review_begin() == 1);
            _exit(0);
        }
        if (!strcmp(argv[1], "interrupted-check")) {
            assert(reserveReview(history));
            _exit(0);
        }
        if (!strcmp(argv[1], "acknowledge")) {
            // A second copy can see the warning during independent readback,
            // but cannot acknowledge it until the owner has finished.
            assert(clot_review_pending() && !reserveReview(history));
            assert(!clot_review_finish(1) && clot_review_pending());
            return 0;
        }
        assert(clot_review_pending() && !clot_review_begin());
        assert(!holdMarker(false));
        assert(!clot_review_finish(0));
        return 0;
    }
    const char *file = "app/review.pending";
    assert(!clot_review_pending() && access("app", F_OK) != 0);
    assert(!reserveReview(NULL));
    assert(clot_review_begin() && clot_review_pending() && !clot_review_begin());
    assert(!reserveReview(history));
    launch(exe, "busy");
    assert(clot_review_finish(1) && !clot_review_pending());
    assert(!clot_review_finish(1));
    launch(exe, "crash");
    assert(clot_review_pending() && !clot_review_begin());
    assert(holdMarker(false) && !clot_review_finish(0) && clot_review_pending());
    assert(holdMarker(false) && !clot_review_finish(2) && clot_review_pending());
    assert(holdMarker(false) && clot_review_finish(1) && !clot_review_pending());

    emptyFile(history, 0600);
    assert(!symlink("history.bin", file));
    assert(clot_review_pending() && !clot_review_begin() && !holdMarker(false));
    assert(!clot_review_finish(1) && !unlink(file));
    assert(!link(history, file));
    assert(clot_review_pending() && !holdMarker(false));
    assert(!clot_review_finish(1) && !unlink(file));
    assert(!mkfifo(file, 0600) && !holdMarker(false));
    assert(!clot_review_finish(1) && !unlink(file));
    assert(!mkdir(file, 0700) && !holdMarker(false));
    assert(!clot_review_finish(1) && !rmdir(file));
    assert(clot_review_begin() && !chmod(file, 0644));
    assert(!clot_review_finish(1) && !holdMarker(false));
    assert(!clot_review_finish(1) && !unlink(file));
    assert(clot_review_begin() && !truncate(file, 1));
    assert(!clot_review_finish(1) && !holdMarker(false));
    assert(!clot_review_finish(1) && !unlink(file));
    assert(clot_review_begin() && !rename(file, "other"));
    emptyFile(file, 0600);
    assert(!clot_review_finish(1) && !unlink(file) && !unlink("other"));
    assert(clot_review_begin() && !rename("app", "old") && !mkdir("app", 0700));
    assert(!clot_review_finish(1) && !rmdir("app"));
    assert(!symlink("old", "app") && clot_review_pending() && !clot_review_begin());
    assert(!unlink("app") && !rename("old", "app") && !unlink(file));
    assert(!chmod("app", 0777) && clot_review_pending() && !clot_review_begin());
    assert(!chmod("app", 0700) && !unlink(history) && !rmdir("app"));
    assert(!mkdir("app", 0700));
    emptyFile(history, 0700);
    assert(clot_review_begin());
    launch(exe, "acknowledge");
    assert(stillHeld());
    launch(exe, "busy");
    assert(stillHeld() && !clot_review_finish(0));
    assert(clot_review_pending() && reserveReview(history));
    assert(clot_review_finish(1) && !clot_review_pending());
    int lock = reservePanel(history);
    assert(lock >= 0 && clot_review_begin() && !clot_review_finish(0));
    assert(!reserveReview(history) && clot_review_pending() && !close(lock));
    // A comparison can be interrupted and performed again without losing
    // the warning. Only a subsequent explicit acknowledgement can clear it.
    struct stat before, after;
    assert(!lstat(file, &before));
    launch(exe, "interrupted-check");
    assert(clot_review_pending() && reserveReview(history));
    launch(exe, "acknowledge");
    assert(!clot_review_finish(0) && clot_review_pending());
    assert(!lstat(file, &after) && sameNode(before, after) && after.st_size == 0);
    assert(reserveReview(history) && !clot_review_begin() && reservePanel(history) < 0);
    assert(!clot_review_finish(0) && clot_review_pending());
    assert(reserveReview(history) && clot_review_finish(1) && !clot_review_pending());
    assert(!unlink(history) && !rmdir("app"));
    assert(!chdir("/") && !rmdir(tmp));
    puts("Review marker: persistence, contention, interrupted parent and replacement checks passed");
    return 0;
}
