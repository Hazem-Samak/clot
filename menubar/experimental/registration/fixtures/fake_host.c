// Test-only substitution for the host identity query. Do not link in Clot.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

int fixture_host(const char *key, void *out, size_t *length, const void *input, size_t input_size) {
    if (!key || !out || !length || *length != 64 || input || input_size) return -1;
    const char *mode = getenv("CLOT_FIXTURE_HOST");
    const char *text = NULL;
    if (!mode) mode = "canonical";
    if (!strcmp(key, "hw.model")) {
        text = !strcmp(mode,"model") ? "Mac16,13" : "Mac16,12";
    } else if (!strcmp(key, "kern.osversion")) {
        text = !strcmp(mode,"build") ? "26C63" : "26C62";
    } else if (!strcmp(key, "hw.machine")) {
        text = !strcmp(mode,"arch") ? "x86_64" : "arm64";
    } else return -1;
    size_t n = strlen(text);
    memcpy(out, text, n+1);
    *length = n+1;
    if (!strcmp(mode,"error")) return -1;
    if (!strcmp(mode,"empty")) *length = 0;
    if (!strcmp(mode,"overflow")) *length = 65;
    if (!strcmp(mode,"truncated")) *length = n-1;
    if (!strcmp(mode,"embedded")) *length = n+2;
    if (!strcmp(mode,"without-nul")) *length = n;
    return 0;
}
