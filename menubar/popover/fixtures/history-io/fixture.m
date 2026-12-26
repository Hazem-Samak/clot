// Fixture-only history path and external disk edits. The staged production
// history_file.m has clot_history_path renamed unused; this replacement returns
// "<CLOT_FIXTURE_ROOT>/history.bin" only when the temporary root is present,
// absolute, under CLOT_FIXTURE_TMP, outside HOME and an existing directory.
// Otherwise it returns "" so production history_io fails closed.
#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static bool fixture_root(const char **out) {
    const char *tmp = getenv("CLOT_FIXTURE_TMP");
    const char *root = getenv("CLOT_FIXTURE_ROOT");
    if (tmp == NULL || tmp[0] != '/' || root == NULL || root[0] != '/') return false;
    if (strstr(root, "..") != NULL) return false;
    size_t tmp_len = strlen(tmp);
    while (tmp_len > 1 && tmp[tmp_len - 1] == '/') tmp_len--;
    if (strncmp(root, tmp, tmp_len) != 0 || root[tmp_len] != '/') return false;
    const char *home = getenv("HOME");
    if (home != NULL && home[0] == '/') {
        size_t home_len = strlen(home);
        while (home_len > 1 && home[home_len - 1] == '/') home_len--;
        if (strncmp(root, home, home_len) == 0 &&
            (root[home_len] == '/' || root[home_len] == '\0')) return false;
    }
    struct stat status;
    if (stat(root, &status) != 0 || !S_ISDIR(status.st_mode)) return false;
    *out = root;
    return true;
}

static bool fixture_child(char *out, size_t cap, const char *name) {
    const char *root = NULL;
    if (!fixture_root(&root)) return false;
    int length = snprintf(out, cap, "%s/%s", root, name);
    return length > 0 && (size_t)length < cap;
}

const char *clot_history_path(void) {
    static char path[PATH_MAX];
    if (!fixture_child(path, sizeof(path), "history.bin")) return "";
    return path;
}

int64_t clot_fixture_replace(void) {
    char history[PATH_MAX];
    char external[PATH_MAX];
    if (!fixture_child(history, sizeof(history), "history.bin") ||
        !fixture_child(external, sizeof(external), "external.bin")) return -1;
    return rename(external, history) == 0 ? 0 : -1;
}

int64_t clot_fixture_delete(void) {
    char history[PATH_MAX];
    if (!fixture_child(history, sizeof(history), "history.bin")) return -1;
    return unlink(history) == 0 ? 0 : -1;
}

int64_t clot_fixture_exists(void) {
    char history[PATH_MAX];
    if (!fixture_child(history, sizeof(history), "history.bin")) return -1;
    struct stat status;
    if (lstat(history, &status) == 0) return 1;
    return errno == ENOENT ? 0 : -1;
}
