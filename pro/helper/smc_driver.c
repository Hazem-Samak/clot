#include "smc_driver.h"

#include <IOKit/IOKitLib.h>
#include <mach/mach_init.h>
#include <string.h>

// Allowlisted FourCC keys. Any other key fails closed before transport.
static const uint32_t clot_smc_allowed_keys[] = {
    CLOT_SMC_KEY('b', 'f', 'D', '0'),
    CLOT_SMC_KEY('b', 'f', 'F', '0'),
    CLOT_SMC_KEY('b', 'f', 'E', '0'),
    CLOT_SMC_KEY('C', 'H', '0', 'B'),
    CLOT_SMC_KEY('C', 'H', '0', 'C'),
    CLOT_SMC_KEY('C', 'H', '0', 'I'),
    CLOT_SMC_KEY('C', 'H', 'I', 'E'),
    CLOT_SMC_KEY('C', 'H', 'T', 'E'),
    CLOT_SMC_KEY('A', 'C', 'L', 'C'),
    CLOT_SMC_KEY('B', 'C', 'L', 'M'),
    CLOT_SMC_KEY('B', 'U', 'I', 'C'),
};

#define CLOT_SMC_ALLOWED_KEY_COUNT \
    (sizeof(clot_smc_allowed_keys) / sizeof(clot_smc_allowed_keys[0]))

// AppleSMC replaces an Auto (0x00) ACLC write with the active hardware LED
// state: 0x00 (Auto), 0x01 (Off), 0x03 (Green) or 0x04 (Amber).
static int clot_smc_aclc_auto_readback_ok(uint8_t byte) {
    return (byte == 0x00 || byte == 0x01 || byte == 0x03 || byte == 0x04)
               ? 1
               : 0;
}

int clot_smc_is_key_allowed(uint32_t key) {
    size_t i = 0;
    while (i < CLOT_SMC_ALLOWED_KEY_COUNT) {
        if (clot_smc_allowed_keys[i] == key) {
            return 1;
        }
        i += 1;
    }
    return 0;
}

int clot_smc_key_format_valid(uint32_t key, uint32_t type, uint32_t size) {
    int is_ui8 = (type == CLOT_SMC_KEY('u', 'i', '8', ' ')) ? 1 : 0;
    int is_ui16 = (type == CLOT_SMC_KEY('u', 'i', '1', '6')) ? 1 : 0;
    int is_ui32 = (type == CLOT_SMC_KEY('u', 'i', '3', '2')) ? 1 : 0;
    int is_hex = (type == CLOT_SMC_KEY('h', 'e', 'x', '_')) ? 1 : 0;
    int is_flag = (type == CLOT_SMC_KEY('f', 'l', 'a', 'g')) ? 1 : 0;

    if (key == CLOT_SMC_KEY('b', 'f', 'D', '0') ||
        key == CLOT_SMC_KEY('b', 'f', 'E', '0')) {
        if (is_ui8 && size == 1) {
            return 1;
        }
        if (is_ui16 && size == 2) {
            return 1;
        }
        if (is_hex && (size == 1 || size == 2)) {
            return 1;
        }
        return 0;
    }
    if (key == CLOT_SMC_KEY('b', 'f', 'F', '0') ||
        key == CLOT_SMC_KEY('C', 'H', '0', 'B') ||
        key == CLOT_SMC_KEY('C', 'H', '0', 'C') ||
        key == CLOT_SMC_KEY('C', 'H', '0', 'I') ||
        key == CLOT_SMC_KEY('C', 'H', 'I', 'E') ||
        key == CLOT_SMC_KEY('A', 'C', 'L', 'C') ||
        key == CLOT_SMC_KEY('B', 'C', 'L', 'M') ||
        key == CLOT_SMC_KEY('B', 'U', 'I', 'C')) {
        return size == 1 && (is_ui8 || is_hex || is_flag) ? 1 : 0;
    }
    if (key == CLOT_SMC_KEY('C', 'H', 'T', 'E')) {
        if (size == 1 && (is_ui8 || is_hex || is_flag)) {
            return 1;
        }
        if (size == 4 && (is_ui32 || is_hex)) {
            return 1;
        }
        return 0;
    }
    return 0;
}

// ---------------------------------------------------------------------------
// Production IOKit transport (AppleSMC)
// ---------------------------------------------------------------------------

static int clot_smc_prod_open(void *ctx) {
    ClotSmcContext *smc = (ClotSmcContext *)ctx;
    if (!smc) {
        return CLOT_SMC_ERR_OPEN;
    }
    if (smc->connection != 0) {
        return CLOT_SMC_OK;
    }
    io_service_t service = IOServiceGetMatchingService(
        kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == 0) {
        return CLOT_SMC_ERR_OPEN;
    }
    io_connect_t connection = 0;
    kern_return_t kr =
        IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS || connection == 0) {
        return CLOT_SMC_ERR_OPEN;
    }
    smc->connection = (uint32_t)connection;
    return CLOT_SMC_OK;
}

static void clot_smc_prod_close(void *ctx) {
    ClotSmcContext *smc = (ClotSmcContext *)ctx;
    if (!smc) {
        return;
    }
    if (smc->connection != 0) {
        IOServiceClose((io_connect_t)smc->connection);
        smc->connection = 0;
    }
}

static int clot_smc_prod_call_struct(void *ctx, uint32_t selector,
                                     const void *input, size_t input_size,
                                     void *output, size_t *output_size) {
    ClotSmcContext *smc = (ClotSmcContext *)ctx;
    if (!smc || smc->connection == 0 || !output_size) {
        return CLOT_SMC_ERR_TRANSPORT;
    }
    size_t count = *output_size;
    kern_return_t kr = IOConnectCallStructMethod(
        (io_connect_t)smc->connection, selector, input, input_size, output,
        &count);
    *output_size = count;
    if (kr != KERN_SUCCESS) {
        return CLOT_SMC_ERR_TRANSPORT;
    }
    return CLOT_SMC_OK;
}

// ---------------------------------------------------------------------------
// Context setup
// ---------------------------------------------------------------------------

void clot_smc_init(ClotSmcContext *ctx, ClotSmcOps ops) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
    ctx->ops = ops;
}

void clot_smc_init_production(ClotSmcContext *ctx) {
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
    ctx->ops.ctx = ctx;
    ctx->ops.open = clot_smc_prod_open;
    ctx->ops.close = clot_smc_prod_close;
    ctx->ops.call_struct = clot_smc_prod_call_struct;
}

int clot_smc_open(ClotSmcContext *ctx) {
    if (!ctx) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (ctx->opened) {
        return CLOT_SMC_OK;
    }
    if (!ctx->ops.open) {
        return CLOT_SMC_ERR_OPEN;
    }
    int rc = ctx->ops.open(ctx->ops.ctx);
    if (rc != CLOT_SMC_OK) {
        return rc < 0 ? rc : CLOT_SMC_ERR_OPEN;
    }
    ctx->opened = 1;
    return CLOT_SMC_OK;
}

void clot_smc_close(ClotSmcContext *ctx) {
    if (!ctx) {
        return;
    }
    if (ctx->opened && ctx->ops.close) {
        ctx->ops.close(ctx->ops.ctx);
    }
    ctx->opened = 0;
}

// ---------------------------------------------------------------------------
// Transport call
// ---------------------------------------------------------------------------

static int clot_smc_call(ClotSmcContext *ctx, ClotSmcKeyData *request,
                         ClotSmcKeyData *reply) {
    if (!ctx->ops.call_struct) {
        return CLOT_SMC_ERR_TRANSPORT;
    }
    ClotSmcKeyData output;
    memset(&output, 0, sizeof(output));
    size_t output_size = CLOT_SMC_KEY_DATA_SIZE;
    int rc = ctx->ops.call_struct(ctx->ops.ctx, CLOT_SMC_SELECTOR, request,
                                  CLOT_SMC_KEY_DATA_SIZE, &output,
                                  &output_size);
    if (rc != 0) {
        return CLOT_SMC_ERR_TRANSPORT;
    }
    if (output_size != CLOT_SMC_KEY_DATA_SIZE) {
        return CLOT_SMC_ERR_INVALID_RESPONSE;
    }
    if (output.result != 0) {
        if (output.result == CLOT_SMC_RESULT_KEY_NOT_FOUND) {
            return CLOT_SMC_ERR_KEY_NOT_FOUND;
        }
        return CLOT_SMC_ERR_RESULT;
    }
    if (reply) {
        *reply = output;
    }
    return CLOT_SMC_OK;
}

// ---------------------------------------------------------------------------
// Raw allowlisted access
// ---------------------------------------------------------------------------

int clot_smc_read_raw(ClotSmcContext *ctx, uint32_t key, uint8_t *out_bytes,
                      uint32_t *out_size, uint32_t *out_type) {
    if (!ctx || !out_bytes || !out_size) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (!clot_smc_is_key_allowed(key)) {
        return CLOT_SMC_ERR_KEY_NOT_ALLOWED;
    }
    int rc = clot_smc_open(ctx);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }

    ClotSmcKeyData request;
    ClotSmcKeyData reply;
    memset(&request, 0, sizeof(request));
    request.key = key;
    request.data8 = CLOT_SMC_CMD_READ_KEY_INFO;
    rc = clot_smc_call(ctx, &request, &reply);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }

    uint32_t size = reply.key_info.data_size;
    uint32_t type = reply.key_info.data_type;
    if (size == 0 || size > CLOT_SMC_MAX_DATA_BYTES || type == 0) {
        return CLOT_SMC_ERR_INVALID_RESPONSE;
    }

    memset(&request, 0, sizeof(request));
    request.key = key;
    request.data8 = CLOT_SMC_CMD_READ_BYTES;
    request.key_info.data_size = size;
    rc = clot_smc_call(ctx, &request, &reply);
    if (rc == CLOT_SMC_ERR_KEY_NOT_FOUND) {
        // Key presence was already established by READ_KEY_INFO; a 0x84 on
        // READ_BYTES is a contradictory response, not an absent key.
        return CLOT_SMC_ERR_RESULT;
    }
    if (rc != CLOT_SMC_OK) {
        return rc;
    }

    memcpy(out_bytes, reply.bytes, size);
    *out_size = size;
    if (out_type) {
        *out_type = type;
    }
    return CLOT_SMC_OK;
}

static int clot_smc_write_no_capture(ClotSmcContext *ctx, uint32_t key,
                                     const uint8_t *bytes, uint32_t size) {
    ClotSmcKeyData request;
    memset(&request, 0, sizeof(request));
    request.key = key;
    request.data8 = CLOT_SMC_CMD_WRITE_BYTES;
    request.key_info.data_size = size;
    memcpy(request.bytes, bytes, size);
    return clot_smc_call(ctx, &request, NULL);
}

static ClotSmcResetEntry *clot_smc_find_reset(ClotSmcContext *ctx,
                                              uint32_t key) {
    size_t i = 0;
    while (i < ctx->reset_count) {
        if (ctx->reset_entries[i].key == key) {
            return &ctx->reset_entries[i];
        }
        i += 1;
    }
    return NULL;
}

static void clot_smc_remove_reset_entry(ClotSmcContext *ctx, uint32_t key) {
    size_t i = 0;
    while (i < ctx->reset_count) {
        if (ctx->reset_entries[i].key == key) {
            size_t j = i;
            while (j + 1 < ctx->reset_count) {
                ctx->reset_entries[j] = ctx->reset_entries[j + 1];
                j += 1;
            }
            ctx->reset_count -= 1;
            memset(&ctx->reset_entries[ctx->reset_count], 0,
                   sizeof(ClotSmcResetEntry));
            return;
        }
        i += 1;
    }
}

int clot_smc_write_raw(ClotSmcContext *ctx, uint32_t key,
                       const uint8_t *bytes, uint32_t size) {
    if (!ctx || !bytes) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (!clot_smc_is_key_allowed(key)) {
        return CLOT_SMC_ERR_KEY_NOT_ALLOWED;
    }
    if (size == 0 || size > CLOT_SMC_MAX_DATA_BYTES) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    int rc = clot_smc_open(ctx);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }

    int added_entry = 0;
    if (!clot_smc_find_reset(ctx, key)) {
        if (ctx->reset_count >= CLOT_SMC_MAX_RESET_KEYS) {
            return CLOT_SMC_ERR_RESET_FULL;
        }
        ClotSmcResetEntry entry;
        memset(&entry, 0, sizeof(entry));
        entry.key = key;
        uint32_t saved_size = 0;
        uint32_t saved_type = 0;
        rc = clot_smc_read_raw(ctx, key, entry.bytes, &saved_size,
                               &saved_type);
        if (rc != CLOT_SMC_OK) {
            return CLOT_SMC_ERR_CAPTURE_FAILED;
        }
        entry.size = saved_size;
        entry.data_type = saved_type;
        ctx->reset_entries[ctx->reset_count] = entry;
        ctx->reset_count += 1;
        added_entry = 1;
    }

    int write_rc = clot_smc_write_no_capture(ctx, key, bytes, size);
    if (write_rc != CLOT_SMC_OK) {
        if (write_rc == CLOT_SMC_ERR_TRANSPORT ||
            write_rc == CLOT_SMC_ERR_RESULT ||
            write_rc == CLOT_SMC_ERR_KEY_NOT_FOUND ||
            write_rc == CLOT_SMC_ERR_INVALID_RESPONSE) {
            // The write may have reached the SMC: keep the captured original
            // bytes in the reset table and report the outcome as uncertain.
            return CLOT_SMC_ERR_UNCERTAIN;
        }
        if (added_entry) {
            // Pre-transport validation failure; no write was attempted.
            clot_smc_remove_reset_entry(ctx, key);
        }
    }
    return write_rc;
}

int clot_smc_restore_all(ClotSmcContext *ctx) {
    if (!ctx) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (ctx->reset_count == 0) {
        return CLOT_SMC_OK;
    }
    int rc = clot_smc_open(ctx);
    if (rc != CLOT_SMC_OK) {
        return CLOT_SMC_ERR_RESTORE_FAILED;
    }
    int any_failed = 0;
    int verified[CLOT_SMC_MAX_RESET_KEYS];
    memset(verified, 0, sizeof(verified));
    size_t count = ctx->reset_count;
    size_t i = count;
    while (i > 0) {
        ClotSmcResetEntry *entry = &ctx->reset_entries[i - 1];
        int aclc_auto =
            (entry->key == CLOT_SMC_KEY('A', 'C', 'L', 'C') &&
             entry->size == 1 &&
             clot_smc_aclc_auto_readback_ok(entry->bytes[0]))
                ? 1
                : 0;
        uint8_t auto_zero = 0x00;
        const uint8_t *write_bytes =
            aclc_auto ? &auto_zero : entry->bytes;
        int write_rc = clot_smc_write_no_capture(
            ctx, entry->key, write_bytes, entry->size);
        int ok = 0;
        if (write_rc == CLOT_SMC_OK) {
            uint8_t read_bytes[CLOT_SMC_MAX_DATA_BYTES];
            uint32_t read_size = 0;
            uint32_t read_type = 0;
            int read_rc = clot_smc_read_raw(ctx, entry->key, read_bytes,
                                            &read_size, &read_type);
            if (read_rc == CLOT_SMC_OK && read_type == entry->data_type &&
                read_size == entry->size) {
                if (aclc_auto) {
                    // AppleSMC immediately replaces Auto (0x00) with the
                    // active hardware LED state (Green/Amber/Off), so verify
                    // the restored Auto state by its valid readback set.
                    if (clot_smc_aclc_auto_readback_ok(read_bytes[0])) {
                        ok = 1;
                    }
                } else if (memcmp(read_bytes, entry->bytes, entry->size) ==
                           0) {
                    ok = 1;
                }
            }
        }
        verified[i - 1] = ok;
        if (!ok) {
            any_failed = 1;
        }
        i -= 1;
    }
    // Keep only entries that were not restored and verified, compacted in
    // their original order so original bytes are never destroyed.
    size_t write_idx = 0;
    size_t read_idx = 0;
    while (read_idx < count) {
        if (!verified[read_idx]) {
            if (write_idx != read_idx) {
                ctx->reset_entries[write_idx] = ctx->reset_entries[read_idx];
            }
            write_idx += 1;
        }
        read_idx += 1;
    }
    size_t remaining = write_idx;
    while (write_idx < CLOT_SMC_MAX_RESET_KEYS) {
        memset(&ctx->reset_entries[write_idx], 0,
               sizeof(ClotSmcResetEntry));
        write_idx += 1;
    }
    ctx->reset_count = remaining;
    return any_failed ? CLOT_SMC_ERR_RESTORE_FAILED : CLOT_SMC_OK;
}

int clot_smc_release_discharge(ClotSmcContext *ctx) {
    if (!ctx) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    const uint32_t keys[3] = {
        CLOT_SMC_KEY('C', 'H', '0', 'I'),
        CLOT_SMC_KEY('C', 'H', 'I', 'E'),
        CLOT_SMC_KEY('b', 'f', 'F', '0'),
    };
    int any_captured = 0;
    size_t i = 0;
    while (i < 3) {
        if (clot_smc_find_reset(ctx, keys[i])) {
            any_captured = 1;
        }
        i += 1;
    }
    if (!any_captured) {
        // Never write uncaptured keys on release. Verify the hardware state
        // read-only so a replacement helper with an empty reset table cannot
        // falsely confirm that discharge was released.
        int open_rc = clot_smc_open(ctx);
        if (open_rc != CLOT_SMC_OK) {
            return CLOT_SMC_ERR_UNCERTAIN;
        }
        int active_found = 0;
        int read_error = 0;
        int verified_keys = 0;
        i = 0;
        while (i < 3) {
            uint8_t buf[CLOT_SMC_MAX_DATA_BYTES];
            uint32_t size = 0;
            uint32_t type = 0;
            memset(buf, 0, sizeof(buf));
            int read_rc =
                clot_smc_read_raw(ctx, keys[i], buf, &size, &type);
            if (read_rc == CLOT_SMC_ERR_KEY_NOT_FOUND) {
                i += 1;
                continue;
            }
            if (read_rc != CLOT_SMC_OK) {
                read_error = 1;
                i += 1;
                continue;
            }
            if (!clot_smc_key_format_valid(keys[i], type, size)) {
                read_error = 1;
                i += 1;
                continue;
            }
            verified_keys += 1;
            uint32_t b = 0;
            while (b < size) {
                if (buf[b] != 0) {
                    active_found = 1;
                }
                b += 1;
            }
            i += 1;
        }
        if (active_found) {
            return CLOT_SMC_ERR_RESTORE_FAILED;
        }
        if (read_error || verified_keys == 0) {
            return CLOT_SMC_ERR_UNCERTAIN;
        }
        return CLOT_SMC_OK;
    }
    int open_rc = clot_smc_open(ctx);
    if (open_rc != CLOT_SMC_OK) {
        return open_rc;
    }
    int first_error = CLOT_SMC_OK;
    i = 0;
    while (i < 3) {
        uint32_t key = keys[i];
        ClotSmcResetEntry *entry = clot_smc_find_reset(ctx, key);
        if (!entry) {
            i += 1;
            continue;
        }
        int write_rc = clot_smc_write_no_capture(ctx, key, entry->bytes,
                                                 entry->size);
        if (write_rc != CLOT_SMC_OK) {
            if (first_error == CLOT_SMC_OK) {
                first_error = write_rc;
            }
            i += 1;
            continue;
        }
        uint8_t verify[CLOT_SMC_MAX_DATA_BYTES];
        uint32_t verify_size = 0;
        uint32_t verify_type = 0;
        int read_rc = clot_smc_read_raw(ctx, key, verify, &verify_size,
                                        &verify_type);
        if (read_rc != CLOT_SMC_OK || verify_type != entry->data_type ||
            verify_size != entry->size ||
            memcmp(verify, entry->bytes, entry->size) != 0) {
            if (first_error == CLOT_SMC_OK) {
                first_error = CLOT_SMC_ERR_UNCERTAIN;
            }
            i += 1;
            continue;
        }
        clot_smc_remove_reset_entry(ctx, key);
        i += 1;
    }
    return first_error;
}

// ---------------------------------------------------------------------------
// Integer value helpers (little-endian for 1/2/4 byte keys)
// ---------------------------------------------------------------------------

static int clot_smc_write_int(ClotSmcContext *ctx, uint32_t key, int value) {
    if (value < 0) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    uint8_t existing[CLOT_SMC_MAX_DATA_BYTES];
    uint32_t size = 0;
    uint32_t type = 0;
    int rc = clot_smc_read_raw(ctx, key, existing, &size, &type);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }
    if (!clot_smc_key_format_valid(key, type, size)) {
        return CLOT_SMC_ERR_UNSUPPORTED_SIZE;
    }
    uint32_t v = (uint32_t)value;
    uint8_t bytes[4];
    memset(bytes, 0, sizeof(bytes));
    if (size == 1) {
        if (v > 0xFFu) {
            return CLOT_SMC_ERR_INVALID_ARGUMENT;
        }
        bytes[0] = (uint8_t)v;
    } else if (size == 2) {
        if (v > 0xFFFFu) {
            return CLOT_SMC_ERR_INVALID_ARGUMENT;
        }
        bytes[0] = (uint8_t)v;
        bytes[1] = (uint8_t)(v >> 8);
    } else if (size == 4) {
        bytes[0] = (uint8_t)v;
        bytes[1] = (uint8_t)(v >> 8);
        bytes[2] = (uint8_t)(v >> 16);
        bytes[3] = (uint8_t)(v >> 24);
    } else {
        return CLOT_SMC_ERR_UNSUPPORTED_SIZE;
    }
    rc = clot_smc_write_raw(ctx, key, bytes, size);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }
    // Independent readback verification: a transport-successful write that
    // cannot be confirmed is an uncertain mutation, never success.
    uint8_t verify[CLOT_SMC_MAX_DATA_BYTES];
    uint32_t verify_size = 0;
    uint32_t verify_type = 0;
    int read_rc = clot_smc_read_raw(ctx, key, verify, &verify_size,
                                    &verify_type);
    if (read_rc != CLOT_SMC_OK || verify_type != type ||
        verify_size != size || memcmp(verify, bytes, size) != 0) {
        return CLOT_SMC_ERR_UNCERTAIN;
    }
    return CLOT_SMC_OK;
}

// ---------------------------------------------------------------------------
// Backend probes
// ---------------------------------------------------------------------------

static int clot_smc_probe_key(ClotSmcContext *ctx, uint32_t key) {
    uint8_t bytes[CLOT_SMC_MAX_DATA_BYTES];
    uint32_t size = 0;
    uint32_t type = 0;
    int rc = clot_smc_read_raw(ctx, key, bytes, &size, &type);
    if (rc != CLOT_SMC_OK) {
        return 0;
    }
    return clot_smc_key_format_valid(key, type, size);
}

typedef enum {
    CLOT_SMC_PROBE_ABSENT = 0,
    CLOT_SMC_PROBE_VALID = 1,
    CLOT_SMC_PROBE_FAILED = 2,
} ClotSmcProbeState;

// Single validated key probe. Distinguishes an absent key (READ_KEY_INFO
// reports 0x84) from a key that is present but unreadable or carries
// invalid format metadata. clot_smc_read_raw only returns
// CLOT_SMC_ERR_KEY_NOT_FOUND for a 0x84 from READ_KEY_INFO; a contradictory
// 0x84 from READ_BYTES is reported as CLOT_SMC_ERR_RESULT and therefore
// treated as FAILED, never ABSENT.
static ClotSmcProbeState clot_smc_probe_key_state(ClotSmcContext *ctx,
                                                  uint32_t key,
                                                  int *out_err) {
    if (out_err) {
        *out_err = CLOT_SMC_OK;
    }
    if (!ctx) {
        if (out_err) {
            *out_err = CLOT_SMC_ERR_INVALID_ARGUMENT;
        }
        return CLOT_SMC_PROBE_FAILED;
    }
    int open_rc = clot_smc_open(ctx);
    if (open_rc != CLOT_SMC_OK) {
        if (out_err) {
            *out_err = open_rc;
        }
        return CLOT_SMC_PROBE_FAILED;
    }
    uint8_t bytes[CLOT_SMC_MAX_DATA_BYTES];
    uint32_t size = 0;
    uint32_t type = 0;
    int rc = clot_smc_read_raw(ctx, key, bytes, &size, &type);
    if (rc == CLOT_SMC_ERR_KEY_NOT_FOUND) {
        return CLOT_SMC_PROBE_ABSENT;
    }
    if (rc != CLOT_SMC_OK) {
        if (out_err) {
            *out_err = rc;
        }
        return CLOT_SMC_PROBE_FAILED;
    }
    if (!clot_smc_key_format_valid(key, type, size)) {
        if (out_err) {
            *out_err = CLOT_SMC_ERR_UNSUPPORTED_SIZE;
        }
        return CLOT_SMC_PROBE_FAILED;
    }
    return CLOT_SMC_PROBE_VALID;
}

int clot_smc_probe_magsafe_led(ClotSmcContext *ctx) {
    if (!ctx) {
        return 0;
    }
    return clot_smc_probe_key(ctx, CLOT_SMC_KEY('A', 'C', 'L', 'C'));
}

int clot_smc_probe_goldengate(ClotSmcContext *ctx) {
    if (!ctx) {
        return 0;
    }
    if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('b', 'f', 'D', '0'))) {
        return 0;
    }
    if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('b', 'f', 'E', '0'))) {
        return 0;
    }
    if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('b', 'f', 'F', '0'))) {
        return 0;
    }
    return 1;
}

int clot_smc_probe_tahoe(ClotSmcContext *ctx, int macos_major) {
    if (!ctx) {
        return 0;
    }
    int err = CLOT_SMC_OK;
    if (macos_major < 27) {
        // macOS 26 and earlier require the charge inhibit keys as well.
        if (clot_smc_probe_key_state(
                ctx, CLOT_SMC_KEY('C', 'H', '0', 'B'), &err) !=
            CLOT_SMC_PROBE_VALID) {
            return 0;
        }
        if (clot_smc_probe_key_state(
                ctx, CLOT_SMC_KEY('C', 'H', '0', 'C'), &err) !=
            CLOT_SMC_PROBE_VALID) {
            return 0;
        }
        if (clot_smc_probe_key_state(
                ctx, CLOT_SMC_KEY('C', 'H', 'T', 'E'), &err) !=
            CLOT_SMC_PROBE_VALID) {
            return 0;
        }
    }
    // Classic Macs expose CH0I+CHIE; M4 (Mac16,12) exposes CHIE only.
    // A present but unreadable/malformed key fails the probe rather than
    // being masked by the other key.
    ClotSmcProbeState ch0i = clot_smc_probe_key_state(
        ctx, CLOT_SMC_KEY('C', 'H', '0', 'I'), &err);
    if (ch0i == CLOT_SMC_PROBE_FAILED) {
        return 0;
    }
    ClotSmcProbeState chie = clot_smc_probe_key_state(
        ctx, CLOT_SMC_KEY('C', 'H', 'I', 'E'), &err);
    if (chie == CLOT_SMC_PROBE_FAILED) {
        return 0;
    }
    if (ch0i != CLOT_SMC_PROBE_VALID && chie != CLOT_SMC_PROBE_VALID) {
        return 0;
    }
    return 1;
}

// ---------------------------------------------------------------------------
// Multi-key write sequencing with rollback
// ---------------------------------------------------------------------------

// Restores the keys successfully written earlier in the same apply operation
// from the reset table, verifying each rollback. Verified entries are removed
// from the reset table; failed rollbacks retain their entries.
static void clot_smc_rollback_written(ClotSmcContext *ctx,
                                      const uint32_t *keys, size_t count) {
    size_t i = count;
    while (i > 0) {
        uint32_t key = keys[i - 1];
        ClotSmcResetEntry *entry = clot_smc_find_reset(ctx, key);
        if (entry) {
            uint32_t size = entry->size;
            uint8_t bytes[CLOT_SMC_MAX_DATA_BYTES];
            memcpy(bytes, entry->bytes, size);
            int write_rc = clot_smc_write_no_capture(ctx, key, bytes, size);
            if (write_rc == CLOT_SMC_OK) {
                uint8_t verify[CLOT_SMC_MAX_DATA_BYTES];
                uint32_t verify_size = 0;
                uint32_t verify_type = 0;
                int read_rc = clot_smc_read_raw(ctx, key, verify,
                                                &verify_size, &verify_type);
                if (read_rc == CLOT_SMC_OK &&
                    verify_type == entry->data_type &&
                    verify_size == size &&
                    memcmp(verify, bytes, size) == 0) {
                    clot_smc_remove_reset_entry(ctx, key);
                }
            }
        }
        i -= 1;
    }
}

static int clot_smc_apply_write_sequence(ClotSmcContext *ctx,
                                         const uint32_t *keys,
                                         const int *values, size_t count) {
    uint32_t written[8];
    size_t written_count = 0;
    size_t i = 0;
    while (i < count) {
        int rc = clot_smc_write_int(ctx, keys[i], values[i]);
        if (rc == CLOT_SMC_OK) {
            if (written_count < sizeof(written) / sizeof(written[0])) {
                written[written_count] = keys[i];
                written_count += 1;
            }
            i += 1;
            continue;
        }
        int uncertain = (rc == CLOT_SMC_ERR_UNCERTAIN) ? 1 : 0;
        if (written_count > 0) {
            clot_smc_rollback_written(ctx, written, written_count);
            return uncertain ? CLOT_SMC_ERR_UNCERTAIN
                             : CLOT_SMC_ERR_PARTIAL_MUTATION;
        }
        return rc;
    }
    return CLOT_SMC_OK;
}

// ---------------------------------------------------------------------------
// GoldenGate SMC backend (bfD0 upper, bfE0 lower, bfF0 activation)
// ---------------------------------------------------------------------------

int clot_smc_apply_goldengate(ClotSmcContext *ctx, int intent, int target,
                              int current_soc, int sailing_lower) {
    if (!ctx) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (current_soc < 0 || current_soc > 100) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (target < 0 || target > 100) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (sailing_lower < 0 || sailing_lower > 100) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    int upper = 0;
    int lower = sailing_lower;
    int activation = 0;
    switch (intent) {
    case CLOT_INTENT_CHARGE:
        if (target < 1 || target > 100) {
            return CLOT_SMC_ERR_INVALID_ARGUMENT;
        }
        upper = target;
        activation = 0;
        break;
    case CLOT_INTENT_HOLD:
        upper = target > 0 ? target : current_soc;
        if (upper < 1 || upper > 100) {
            return CLOT_SMC_ERR_INVALID_ARGUMENT;
        }
        activation = 0;
        break;
    case CLOT_INTENT_DISCHARGE:
        // Default discharge floor is 5 when no target is supplied.
        upper = 100;
        lower = target > 0 ? target : 5;
        if (lower < 1 || lower > 100) {
            return CLOT_SMC_ERR_INVALID_ARGUMENT;
        }
        activation = 1;
        break;
    case CLOT_INTENT_OFF:
        upper = 100;
        lower = 0;
        activation = 0;
        break;
    default:
        return CLOT_SMC_ERR_UNSUPPORTED_INTENT;
    }

    const uint32_t keys[3] = {
        CLOT_SMC_KEY('b', 'f', 'D', '0'),
        CLOT_SMC_KEY('b', 'f', 'E', '0'),
        CLOT_SMC_KEY('b', 'f', 'F', '0'),
    };
    int values[3] = {upper, lower, activation};
    return clot_smc_apply_write_sequence(ctx, keys, values, 3);
}

// ---------------------------------------------------------------------------
// Tahoe SMC backend (CH0B/CH0C/CHTE charge inhibit, CH0I/CHIE discharge)
// ---------------------------------------------------------------------------

static int clot_smc_apply_tahoe_writes(ClotSmcContext *ctx, int intent,
                                       int include_charge_keys) {
    int inhibit =
        (intent == CLOT_INTENT_HOLD || intent == CLOT_INTENT_DISCHARGE) ? 1
                                                                       : 0;
    int discharge = (intent == CLOT_INTENT_DISCHARGE) ? 1 : 0;

    // Preflight-validate every candidate key before issuing a single write.
    // Each probe validates presence, format metadata and readability, so
    // malformed or unreadable metadata can never leave a partial mutation.
    int err = CLOT_SMC_OK;
    if (include_charge_keys) {
        const uint32_t charge_keys[3] = {
            CLOT_SMC_KEY('C', 'H', '0', 'B'),
            CLOT_SMC_KEY('C', 'H', '0', 'C'),
            CLOT_SMC_KEY('C', 'H', 'T', 'E'),
        };
        size_t i = 0;
        while (i < 3) {
            ClotSmcProbeState state =
                clot_smc_probe_key_state(ctx, charge_keys[i], &err);
            if (state == CLOT_SMC_PROBE_FAILED) {
                return err;
            }
            if (state != CLOT_SMC_PROBE_VALID) {
                return CLOT_SMC_ERR_KEY_NOT_FOUND;
            }
            i += 1;
        }
    }

    ClotSmcProbeState ch0i = clot_smc_probe_key_state(
        ctx, CLOT_SMC_KEY('C', 'H', '0', 'I'), &err);
    if (ch0i == CLOT_SMC_PROBE_FAILED) {
        return err;
    }
    ClotSmcProbeState chie = clot_smc_probe_key_state(
        ctx, CLOT_SMC_KEY('C', 'H', 'I', 'E'), &err);
    if (chie == CLOT_SMC_PROBE_FAILED) {
        return err;
    }

    uint32_t keys[5];
    int values[5];
    size_t count = 0;
    size_t discharge_count = 0;
    if (include_charge_keys) {
        keys[count] = CLOT_SMC_KEY('C', 'H', '0', 'B');
        values[count] = inhibit;
        count += 1;
        keys[count] = CLOT_SMC_KEY('C', 'H', '0', 'C');
        values[count] = inhibit;
        count += 1;
        keys[count] = CLOT_SMC_KEY('C', 'H', 'T', 'E');
        values[count] = inhibit;
        count += 1;
    }
    if (ch0i == CLOT_SMC_PROBE_VALID) {
        keys[count] = CLOT_SMC_KEY('C', 'H', '0', 'I');
        values[count] = discharge;
        count += 1;
        discharge_count += 1;
    }
    if (chie == CLOT_SMC_PROBE_VALID) {
        keys[count] = CLOT_SMC_KEY('C', 'H', 'I', 'E');
        values[count] = discharge;
        count += 1;
        discharge_count += 1;
    }
    if (discharge_count == 0) {
        return CLOT_SMC_ERR_KEY_NOT_FOUND;
    }
    return clot_smc_apply_write_sequence(ctx, keys, values, count);
}

int clot_smc_apply_tahoe(ClotSmcContext *ctx, int macos_major, int intent,
                         int target, int current_soc) {
    if (!ctx) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    switch (intent) {
    case CLOT_INTENT_CHARGE:
    case CLOT_INTENT_HOLD:
    case CLOT_INTENT_DISCHARGE:
    case CLOT_INTENT_OFF:
        break;
    default:
        return CLOT_SMC_ERR_UNSUPPORTED_INTENT;
    }
    // Domain validation happens before the macOS restriction so malformed
    // arguments are never reported as an unsupported-macOS refusal.
    if (current_soc < 0 || current_soc > 100) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (intent == CLOT_INTENT_CHARGE) {
        if (target < 1 || target > 100) {
            return CLOT_SMC_ERR_INVALID_ARGUMENT;
        }
    } else if (target < 0 || target > 100) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    if (macos_major >= 27) {
        // RE report: Tahoe SMC backend on macOS 27+ only supports discharge.
        if (intent != CLOT_INTENT_DISCHARGE) {
            return CLOT_SMC_ERR_UNSUPPORTED_MACOS;
        }
        return clot_smc_apply_tahoe_writes(ctx, intent, 0);
    }
    return clot_smc_apply_tahoe_writes(ctx, intent, 1);
}

// ---------------------------------------------------------------------------
// MagSafe LED (ACLC)
// ---------------------------------------------------------------------------

int clot_smc_set_magsafe_led(ClotSmcContext *ctx, int mode) {
    if (!ctx) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    uint32_t key = CLOT_SMC_KEY('A', 'C', 'L', 'C');
    if (mode == CLOT_LED_AUTO) {
        uint8_t existing[CLOT_SMC_MAX_DATA_BYTES];
        uint32_t size = 0;
        uint32_t type = 0;
        int rc = clot_smc_read_raw(ctx, key, existing, &size, &type);
        if (rc != CLOT_SMC_OK) {
            return rc;
        }
        if (!clot_smc_key_format_valid(key, type, size) || size != 1) {
            return CLOT_SMC_ERR_UNSUPPORTED_SIZE;
        }
        uint8_t zero = 0x00;
        rc = clot_smc_write_raw(ctx, key, &zero, 1);
        if (rc != CLOT_SMC_OK) {
            return rc;
        }
        // Writing Auto hands LED control back to firmware, which immediately
        // replaces 0x00 with the active hardware LED state. Accept those
        // valid states instead of demanding an exact 0x00 readback.
        uint8_t verify[CLOT_SMC_MAX_DATA_BYTES];
        uint32_t verify_size = 0;
        uint32_t verify_type = 0;
        int read_rc =
            clot_smc_read_raw(ctx, key, verify, &verify_size, &verify_type);
        if (read_rc != CLOT_SMC_OK || verify_type != type ||
            verify_size != size ||
            !clot_smc_aclc_auto_readback_ok(verify[0])) {
            return CLOT_SMC_ERR_UNCERTAIN;
        }
        return CLOT_SMC_OK;
    }
    int value = 0;
    switch (mode) {
    case CLOT_LED_GREEN:
        value = 0x03;
        break;
    case CLOT_LED_AMBER:
        value = 0x04;
        break;
    case CLOT_LED_OFF:
        value = 0x01;
        break;
    default:
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    return clot_smc_write_int(ctx, key, value);
}
