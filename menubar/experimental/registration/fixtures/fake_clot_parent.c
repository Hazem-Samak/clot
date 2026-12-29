// Fixture-only fake Clot parent for isolated ClotRegistration tests. It is
// NOT Clot, has no UI/power/network/helper behavior, and simply spawns the
// sibling ClotRegistration in its own Contents/MacOS directory with the test
// arguments, waits (EINTR-safe) and mirrors its exit status. No shell.
#define _DARWIN_C_SOURCE 1
#include <errno.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

int main(int argc, char **argv) {
    char raw[PATH_MAX];
    uint32_t size = (uint32_t)sizeof raw;
    if (_NSGetExecutablePath(raw, &size) != 0) return 2;
    char resolved[PATH_MAX];
    if (!realpath(raw, resolved)) return 2;
    char *slash = strrchr(resolved, '/');
    if (!slash || slash == resolved) return 2;
    *slash = 0;
    char sibling[PATH_MAX];
    if (snprintf(sibling, sizeof sibling, "%s/ClotRegistration", resolved) >= (int)sizeof sibling) return 2;

    char **child_argv = calloc((size_t)argc + 1u, sizeof *child_argv);
    if (!child_argv) return 2;
    child_argv[0] = sibling;
    for (int i = 1; i < argc; i++) child_argv[i] = argv[i];
    child_argv[argc] = NULL;

    pid_t child = 0;
    int spawn_error = posix_spawn(&child, sibling, NULL, NULL, child_argv, environ);
    free(child_argv);
    if (spawn_error != 0 || child <= 1) return 2;
    int status = 0;
    for (;;) {
        pid_t w = waitpid(child, &status, 0);
        if (w < 0 && errno == EINTR) continue;
        if (w != child) return 2;
        break;
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return 2;
}
