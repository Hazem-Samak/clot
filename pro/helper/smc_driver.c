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
        ctx->reset_entries[ctx->reset_count] = entry;
        ctx->reset_count += 1;
    }

    return clot_smc_write_no_capture(ctx, key, bytes, size);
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
        return rc;
    }
    int first_error = CLOT_SMC_OK;
    size_t count = ctx->reset_count;
    size_t i = count;
    while (i > 0) {
        ClotSmcResetEntry *entry = &ctx->reset_entries[i - 1];
        int write_rc = clot_smc_write_no_capture(ctx, entry->key,
                                                 entry->bytes, entry->size);
        if (write_rc != CLOT_SMC_OK && first_error == CLOT_SMC_OK) {
            first_error = write_rc;
        }
        i -= 1;
    }
    memset(ctx->reset_entries, 0, sizeof(ctx->reset_entries));
    ctx->reset_count = 0;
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
    return clot_smc_write_raw(ctx, key, bytes, size);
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
    if (size != 1 && size != 2 && size != 4) {
        return 0;
    }
    return 1;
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
    if (macos_major >= 27) {
        // macOS 27+ exposes discharge keys only; charge keys are gone.
        if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('C', 'H', '0', 'I'))) {
            return 0;
        }
        if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('C', 'H', 'I', 'E'))) {
            return 0;
        }
        return 1;
    }
    if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('C', 'H', '0', 'B'))) {
        return 0;
    }
    if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('C', 'H', '0', 'C'))) {
        return 0;
    }
    if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('C', 'H', 'T', 'E'))) {
        return 0;
    }
    if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('C', 'H', '0', 'I'))) {
        return 0;
    }
    if (!clot_smc_probe_key(ctx, CLOT_SMC_KEY('C', 'H', 'I', 'E'))) {
        return 0;
    }
    return 1;
}

// ---------------------------------------------------------------------------
// GoldenGate SMC backend (bfD0 upper, bfE0 lower, bfF0 activation)
// ---------------------------------------------------------------------------

int clot_smc_apply_goldengate(ClotSmcContext *ctx, int intent, int target,
                              int current_soc, int sailing_lower) {
    if (!ctx) {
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

    int rc = clot_smc_write_int(ctx, CLOT_SMC_KEY('b', 'f', 'D', '0'), upper);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }
    rc = clot_smc_write_int(ctx, CLOT_SMC_KEY('b', 'f', 'E', '0'), lower);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }
    rc = clot_smc_write_int(ctx, CLOT_SMC_KEY('b', 'f', 'F', '0'), activation);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }
    return CLOT_SMC_OK;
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
    int rc = CLOT_SMC_OK;
    if (include_charge_keys) {
        rc = clot_smc_write_int(ctx, CLOT_SMC_KEY('C', 'H', '0', 'B'), inhibit);
        if (rc != CLOT_SMC_OK) {
            return rc;
        }
        rc = clot_smc_write_int(ctx, CLOT_SMC_KEY('C', 'H', '0', 'C'), inhibit);
        if (rc != CLOT_SMC_OK) {
            return rc;
        }
        rc = clot_smc_write_int(ctx, CLOT_SMC_KEY('C', 'H', 'T', 'E'), inhibit);
        if (rc != CLOT_SMC_OK) {
            return rc;
        }
    }
    rc = clot_smc_write_int(ctx, CLOT_SMC_KEY('C', 'H', '0', 'I'), discharge);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }
    rc = clot_smc_write_int(ctx, CLOT_SMC_KEY('C', 'H', 'I', 'E'), discharge);
    if (rc != CLOT_SMC_OK) {
        return rc;
    }
    return CLOT_SMC_OK;
}

int clot_smc_apply_tahoe(ClotSmcContext *ctx, int macos_major, int intent,
                         int target, int current_soc) {
    if (!ctx) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    (void)target;
    (void)current_soc;
    if (macos_major >= 27) {
        // RE report: Tahoe SMC backend on macOS 27+ only supports discharge.
        if (intent != CLOT_INTENT_DISCHARGE) {
            return CLOT_SMC_ERR_UNSUPPORTED_MACOS;
        }
        return clot_smc_apply_tahoe_writes(ctx, intent, 0);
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
    return clot_smc_apply_tahoe_writes(ctx, intent, 1);
}

// ---------------------------------------------------------------------------
// MagSafe LED (ACLC)
// ---------------------------------------------------------------------------

int clot_smc_set_magsafe_led(ClotSmcContext *ctx, int mode) {
    if (!ctx) {
        return CLOT_SMC_ERR_INVALID_ARGUMENT;
    }
    int value = 0;
    switch (mode) {
    case CLOT_LED_AUTO:
        value = 0x00;
        break;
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
    return clot_smc_write_int(ctx, CLOT_SMC_KEY('A', 'C', 'L', 'C'), value);
}
