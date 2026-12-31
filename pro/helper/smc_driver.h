// Clot Pro helper AppleSMC driver.
//
// Uses the verified 80-byte AppleSMC ABI layout from smc/README.md.
// All transport access goes through the injectable ClotSmcOps vtable so
// offline tests never open a real AppleSMC connection.
//
// Only the eleven allowlisted FourCC keys can be read or written:
//   bfD0 bfF0 bfE0 CH0B CH0C CH0I CHIE CHTE ACLC BCLM BUIC
#ifndef CLOT_SMC_DRIVER_H
#define CLOT_SMC_DRIVER_H

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "clot_helper_protocol.h"

#define CLOT_SMC_SELECTOR 2u
#define CLOT_SMC_CMD_READ_BYTES 5u
#define CLOT_SMC_CMD_WRITE_BYTES 6u
#define CLOT_SMC_CMD_READ_KEY_INFO 9u
#define CLOT_SMC_KEY_DATA_SIZE 80u
#define CLOT_SMC_MAX_DATA_BYTES 32u
#define CLOT_SMC_MAX_RESET_KEYS 16u
#define CLOT_SMC_RESULT_KEY_NOT_FOUND 0x84u

// Big-endian FourCC key encoding (matches smc/codec.blood).
#define CLOT_SMC_KEY(a, b, c, d)                                              \
    (((uint32_t)(uint8_t)(a) << 24) | ((uint32_t)(uint8_t)(b) << 16) |       \
     ((uint32_t)(uint8_t)(c) << 8) | (uint32_t)(uint8_t)(d))

typedef struct {
    uint8_t major;
    uint8_t minor;
    uint8_t build;
    uint8_t reserved;
    uint16_t release;
} ClotSmcVers;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpu_p_limit;
    uint32_t gpu_p_limit;
    uint32_t mem_p_limit;
} ClotSmcPLimitData;

typedef struct {
    uint32_t data_size;
    uint32_t data_type;
    uint8_t data_attributes;
    uint8_t trailing_pad[3];
} ClotSmcKeyInfo;

typedef struct {
    uint32_t key;
    ClotSmcVers vers;
    uint8_t vers_pad[2];
    ClotSmcPLimitData p_limit_data;
    ClotSmcKeyInfo key_info;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint8_t data8_pad;
    uint32_t data32;
    uint8_t bytes[32];
} ClotSmcKeyData;

static_assert(sizeof(ClotSmcVers) == 6, "ClotSmcVers must be 6 bytes");
static_assert(sizeof(ClotSmcPLimitData) == 16,
               "ClotSmcPLimitData must be 16 bytes");
static_assert(sizeof(ClotSmcKeyInfo) == 12,
               "ClotSmcKeyInfo must be 12 bytes");
static_assert(sizeof(ClotSmcKeyData) == 80,
               "ClotSmcKeyData must match the 80-byte AppleSMC ABI");
static_assert(offsetof(ClotSmcKeyData, key) == 0, "key offset");
static_assert(offsetof(ClotSmcKeyData, vers) == 4, "vers offset");
static_assert(offsetof(ClotSmcKeyData, vers_pad) == 10, "vers_pad offset");
static_assert(offsetof(ClotSmcKeyData, p_limit_data) == 12,
               "p_limit_data offset");
static_assert(offsetof(ClotSmcKeyData, key_info) == 28, "key_info offset");
static_assert(offsetof(ClotSmcKeyData, result) == 40, "result offset");
static_assert(offsetof(ClotSmcKeyData, status) == 41, "status offset");
static_assert(offsetof(ClotSmcKeyData, data8) == 42, "data8 offset");
static_assert(offsetof(ClotSmcKeyData, data8_pad) == 43, "data8_pad offset");
static_assert(offsetof(ClotSmcKeyData, data32) == 44, "data32 offset");
static_assert(offsetof(ClotSmcKeyData, bytes) == 48, "bytes offset");

// Driver error codes.
enum {
    CLOT_SMC_OK = 0,
    CLOT_SMC_ERR_KEY_NOT_ALLOWED = -100,
    CLOT_SMC_ERR_OPEN = -101,
    CLOT_SMC_ERR_TRANSPORT = -102,
    CLOT_SMC_ERR_RESULT = -103,
    CLOT_SMC_ERR_INVALID_RESPONSE = -104,
    CLOT_SMC_ERR_INVALID_ARGUMENT = -105,
    CLOT_SMC_ERR_UNSUPPORTED_INTENT = -106,
    CLOT_SMC_ERR_UNSUPPORTED_MACOS = -107,
    CLOT_SMC_ERR_CAPTURE_FAILED = -108,
    CLOT_SMC_ERR_UNSUPPORTED_SIZE = -109,
    CLOT_SMC_ERR_RESET_FULL = -110,
    CLOT_SMC_ERR_PARTIAL_MUTATION = -111,
    CLOT_SMC_ERR_UNCERTAIN = -112,
    CLOT_SMC_ERR_RESTORE_FAILED = -113,
    CLOT_SMC_ERR_KEY_NOT_FOUND = -114,
};

// Injectable transport. Production implementations use IOKit AppleSMC;
// tests provide an in-memory fake. call_struct mirrors
// IOConnectCallStructMethod and returns 0 on success.
typedef struct {
    void *ctx;
    int (*open)(void *ctx);
    void (*close)(void *ctx);
    int (*call_struct)(void *ctx, uint32_t selector, const void *input,
                       size_t input_size, void *output, size_t *output_size);
} ClotSmcOps;

typedef struct {
    uint32_t key;
    uint32_t size;
    uint32_t data_type;
    uint8_t bytes[CLOT_SMC_MAX_DATA_BYTES];
} ClotSmcResetEntry;

typedef struct {
    ClotSmcOps ops;
    ClotSmcResetEntry reset_entries[CLOT_SMC_MAX_RESET_KEYS];
    size_t reset_count;
    int opened;
    uint32_t connection;
} ClotSmcContext;

void clot_smc_init(ClotSmcContext *ctx, ClotSmcOps ops);
void clot_smc_init_production(ClotSmcContext *ctx);

int clot_smc_open(ClotSmcContext *ctx);
void clot_smc_close(ClotSmcContext *ctx);
int clot_smc_is_key_allowed(uint32_t key);

// Raw allowlisted key access. write_raw captures the original value in
// the reset table before the first write to that key.
int clot_smc_read_raw(ClotSmcContext *ctx, uint32_t key, uint8_t *out_bytes,
                      uint32_t *out_size, uint32_t *out_type);
int clot_smc_write_raw(ClotSmcContext *ctx, uint32_t key,
                       const uint8_t *bytes, uint32_t size);

// Writes back every saved reset entry in reverse order, independently reads
// back and verifies each restored key, and removes only verified entries.
// Failed entries are retained in the reset table. Returns
// CLOT_SMC_ERR_RESTORE_FAILED if any entry could not be restored/verified.
int clot_smc_restore_all(ClotSmcContext *ctx);

// Explicitly releases discharge keys (CH0I, CHIE and bfF0).
//
// When one or more discharge keys are present in the reset table (captured
// and modified by this helper session), restores each captured key's saved
// bytes, verifies each via independent readback including type/size/bytes,
// and removes only verified reset entries. Uncaptured keys are never written.
// This is permitted on macOS 27+ even though normal Tahoe writes are
// restricted.
//
// When no discharge key is captured (for example a replacement helper with
// an empty reset table), performs read-only hardware verification with zero
// writes: opens the SMC, reads CH0I, CHIE and bfF0, skips keys reported as
// not found (0x84), validates each present key's format, and confirms every
// byte is zero. Returns CLOT_SMC_OK only when at least one discharge key was
// independently read and every present discharge key is all-zero. Returns
// CLOT_SMC_ERR_RESTORE_FAILED when any present discharge key has a non-zero
// byte (discharge still active); positive evidence of active discharge takes
// priority over any subsequent key read or format error. Returns
// CLOT_SMC_ERR_UNCERTAIN when no active discharge key was observed but a key
// cannot be read or fails format validation, when no discharge key is
// present, or when the SMC cannot be opened for uncaptured-key verification.
int clot_smc_release_discharge(ClotSmcContext *ctx);

// Per-key SMC type/size metadata validation. Returns 1 when the key's
// (type, size) combination is accepted, 0 otherwise.
int clot_smc_key_format_valid(uint32_t key, uint32_t type, uint32_t size);

// Returns 1 when the backend's keys are readable and usable, 0 otherwise.
int clot_smc_probe_goldengate(ClotSmcContext *ctx);
int clot_smc_probe_tahoe(ClotSmcContext *ctx, int macos_major);
int clot_smc_probe_magsafe_led(ClotSmcContext *ctx);

// Backend apply operations. Return CLOT_SMC_OK or a negative error.
int clot_smc_apply_goldengate(ClotSmcContext *ctx, int intent, int target,
                              int current_soc, int sailing_lower);
int clot_smc_apply_tahoe(ClotSmcContext *ctx, int macos_major, int intent,
                         int target, int current_soc);
int clot_smc_set_magsafe_led(ClotSmcContext *ctx, int mode);

#endif // CLOT_SMC_DRIVER_H
