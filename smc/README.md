# Clot SMC diagnostics • Phase 3B.3

The `clot.smc` Blood package is separate from the battery monitor. The monitor uses
IOPowerSources. Its manifest has no diagnostic imports, and its tests exclude this package.

## Safety boundary

- Default `smc/` builds and tests have no hardware entry point. `ffi.blood` declares
  private symbols. Routine tests use synthetic records or in-memory fakes.
- All three `.blood.in` templates stay disabled and outside Blood source discovery.
  Each live attempt requires separate approval from the Mac’s owner. No template accepts
  arguments, runs as root, opens more than one connection, scans keys or retries.
  None implements a write or changes charging.
- `main.blood.in` (3B.1) and `value_main.blood.in` (3B.2) begin with a single `BUIC`
  metadata request (selector 2, command 9). Phase 3B.1 stops there.
- Phase 3B.2 permits one additional request on the same connection only when
  metadata transport and SMC status both succeed, exactly 80 bytes are returned,
  the type is `0x75693820` (`ui8` with a trailing space), and the size is 1.
  The value request uses selector 2, command 5 and size 1. Both requests must match
  fixed 80-byte fixtures. Each call has fresh output storage and an 80-byte capacity.
  Only the first payload byte is reported after the second call, count and SMC result
  pass validation. The probe reports an unsigned byte without assigning it a unit.
- `limits_main.blood.in` (3B.3) preflights six metadata requests, in order:
  `CH0B`, `CH0C`, `CHTE`, `bfD0`, `bfE0`, `bfF0`. It checks each 80-byte request
  against its own fixed fixture. Only selector 2 and command 9 are admitted.
  The diagnostic never requests a value. Each key has a fresh zeroed output
  record and an initial capacity of 80 bytes.
- It advances to the next key on valid metadata, size zero, SMC key not found
  (`0x84`), or IOKit NotFound, NotPrivileged or NotPermitted. Busy, unexpected
  errors, malformed replies and invalid nonempty metadata stop the sequence.
  A transport failure leaves the returned record uninterpreted, even if the count
  is still 80. A completed sequence can include individual denials.
- Check the stage and all cleanup codes. A zero process exit alone is insufficient.

## Phase 3B.3 result • 2026-12-24 14:11:52 UTC

**None of the six keys returned usable metadata** to Clot on this M4 running
macOS 27.3 (26C62). The unprivileged diagnostic opened AppleSMC once, requested
metadata once per key in the approved order, and completed cleanup successfully.

| Keys | IOKit return | SMC result | Interpretation |
|---|---|---|---|
| `CH0B`, `CH0C`, `CHTE` | 0, count 80 | 132 (`0x84`) | Key lookup reported “not found.” |
| `bfD0`, `bfE0`, `bfF0` | `0xe00002c1` (−536870207) | Unavailable | IOKit denied metadata access (`kIOReturnNotPrivileged`). |

The first three lookups returned an SMC error. No size was established for these
keys. The [zero-length entries reported on an earlier beta](https://github.com/charlie0129/batt/issues/152)
describe a different observation. For the last three, the count remained 80 on
transport failure. That count tells us nothing about the contents of the buffer.

Clot follows the [community SMC result mapping](https://github.com/acidanthera/VirtualSMC/blob/ebea72683642b3f15e25f7d6f73c73e29d39222f/VirtualSMCSDK/AppleSmc.h#L189) for `0x84`.
The macOS SDK defines `kIOReturnNotPrivileged` in `IOKit/IOReturn.h`. These
observations do not establish physical absence, the exact access policy, or
what macOS would allow through other interfaces.

**Decision:** Keep the monitor on IOPowerSources. Leave charging controls disabled.
This attempt is complete. No values were requested, no charging changes were made,
and any further live operation requires separate approval.

All 51 offline tests passed in development, release, ASan and UBSan runs. An
independent simulator checked 98 scenarios. The gate rejected all 122,400
single-byte changes to the six canonical requests. Default check and lint passed;
the disposable executable build had three unused-export warnings for offline helpers.

## Phase 3B.2 result • 2026-12-24 13:57:17–18 UTC

On an M4 running macOS 27.3 (26C62), the single unprivileged `BUIC` value request
returned **80** (`0x50`). Metadata again reported `ui8 ` and size 1. Both replies were
80-byte records. All return, result and cleanup codes were zero.

After the connection closed, Clot's public IOPowerSources monitor reported **80%**,
external power connected and not charging. `pmset -g batt` reported **80%** on AC
and not charging. The three readings were taken within adjacent clock seconds.

This sample supports the hypothesis that `BUIC` corresponds to the displayed charge
level. One observation cannot verify units across charge levels, rounding, or how
quickly readings update. It gives no evidence of permission to control charging.
The regular monitor continues to use the documented public APIs.

The 39 offline tests passed in development, release, ASan and UBSan configurations.
The independent simulator checked 36 native-interface scenarios, including denial,
changed metadata and invalid response sizes. An independent gate test covered every
single-byte alteration to the value request and every catalog key with sizes 1–32.
The default package lint was clean. Staging the value entry produces the same three
unused-export warnings for offline decoding helpers as the metadata-only entry.

## Phase 3B.1 result • 2026-12-24 13:44:46 UTC

**The one authorized attempt is complete.** On Apple Silicon (M4), macOS 27.3
build 26C62, the unprivileged diagnostic opened one AppleSMC connection and sent
one `BUIC` metadata request. The 80-byte response reported type `0x75693820`
(FourCC `ui8` with one trailing space) and size 1. The 80 bytes are the response
record; the one byte is the declared value width. No value was requested.

```text
stage=complete non_root=yes open_rc=0 call_rc=0 output_count=80 smc_result=0 data_type=1969829920 data_size=1 cleanup=task_dealloc:0,service_release:0,connection_close:0
```

All three cleanup operations returned success. The probe did not request a second key,
test a charge-control entitlement or modify charging. A new attempt, including any
value read, requires new approval.

The default package passed check and lint. In an isolated copy without native imports
or a diagnostic entry point, all 29 tests passed in development, release, ASan and
UBSan runs. A separate native-interface simulator checked the staged entry in 21
scenarios, including a task-right cleanup failure that must prevent the metadata call.
An independent gate check rejected all 20,400 possible single-byte changes to the
canonical request. Staging the template produces three unused-export lint warnings for
offline decoding helpers; no live provider was added to the monitor.

## ABI layout

Canonical community layout (smcFanControl `smc.h`, gosmc `driver_darwin.go`) matches local
clang layout and Blood `@repr(C)` layout. ABI sizes, alignments, and offsets are unchanged;
padding is represented by explicit byte fields so every byte is initialized.

| Type | Size | Align | Field offsets |
|---|---:|---:|---|
| `SmcVers` | 6 | 2 | major 0, minor 1, build 2, reserved 3, release 4 |
| `SmcPLimitData` | 16 | 4 | version 0, length 2, cpu_p_limit 4, gpu_p_limit 8, mem_p_limit 12 |
| `SmcKeyInfo` | 12 | 4 | data_size 0, data_type 4, data_attributes 8, trailing_pad 9..11 |
| `SmcKeyData` | 80 | 4 | key 0, vers 4, vers_pad 10..11, p_limit_data 12, key_info 28, result 40, status 41, data8 42, data8_pad 43, data32 44, bytes 48..79 |

Corrections and evidence for the request representation:

- Implicit C padding at `SmcKeyData` offsets 10..11 and 43, and inside the 12-byte
  `SmcKeyInfo` at offsets 37..39, used to be left unspecified by struct constructors.
  Those bytes are now explicit fields (`vers_pad`, `data8_pad`, `key_info.trailing_pad`)
  initialized in `smc_key_data_zeroed()`.
- `abi.blood` provides `smc_key_data_to_bytes` and `smc_key_data_from_bytes` using explicit
  ABI offsets and little-endian field encoding (macOS runs little-endian on arm64/x86_64).
- Tests compare every byte of a READ_KEY_INFO request and a READ_BYTES request against
  independent 80-byte literal fixtures, and marker values verify all field offsets including
  padding. A disposable clang layout probe confirmed the explicit-padding structs have the
  same size, alignment, and offsets as the canonical structs.
- A disposable LLVM IR probe (not a live call) confirmed `IOConnectCallStructMethod` still
  lowers to `i32(i32, i32, ptr, i64, ptr, ptr)`, receives selector `i32 2`, input size
  `i64 80`, separate input/output pointers and an in/out count pointer, and that
  `smc_key_data_zeroed` stores every byte at offsets 0..79, including 10, 11, 37..39, 43.
  It also showed the returned count is loaded back from the count pointer after the call.

## Selector and command terminology

- **Selector** is the fixed AppleSMC user-client method selector `SMC_SELECTOR = 2`. That one
  selector is shared by multiple SMC commands and does not identify a read by itself.
- **Command** is the value in `SmcKeyData.data8`: `SMC_CMD_READ_KEY_INFO = 9` or
  `SMC_CMD_READ_BYTES = 5`. These are the only command values this package defines or allows.
- There is no write builder. The simulated dispatch path rejects commands other than 5 or 9
  and selectors other than 2. The generic IOKit method itself carries no read-only guarantee.

## Offline request validation

- The raw boundary is package-private: `SmcTransport` takes only `SmcValidatedRequest`, the
  reply record `SmcCallReply` is private, and `AppleSmcReadOnlySys` is a private inert
  extern service. The public package surface does not expose a generic selector or call.
- The builders accept a key. Dispatch checks it against the 12-key offline catalog.
  Membership in this catalog grants no permission to query hardware. Package privacy
  prevents access from the monitor; code within the diagnostic package remains trusted.
- `smc_validate_request_fails` runs before every simulated dispatch and checks, in order:
  1. selector equals 2;
  2. input size equals 80 and output capacity equals 80 (never above the 80-byte allocation);
  3. key is in the 12-key allowlist;
  4. command is 9 or 5;
  5. READ_KEY_INFO data size is 0; READ_BYTES data size is 1..=32;
  6. the entire 80-byte request equals the canonical request for that key/command/size, so
     every other byte must be zero.
  Any failure returns `SmcError` before the transport service is called.
- The recording fake in `smc_tests.blood` logs selector, input size, output capacity, and
  all 80 request bytes for every call. Tests assert exact two-call order
  (READ_KEY_INFO then READ_BYTES) for successful reads, exact byte fixtures, zero calls for
  disallowed keys and malformed requests, exactly one call after first-step errors (including
  short returned count), and exactly two calls after second-step errors. An unexpected extra or
  duplicate call changes the log length and fails the assertions.

## Returned count, error ordering, and capacities

- `SmcCallReply` carries the transport return code, the 80-byte output record, and the
  actual returned output count (`output_size`), which is never assumed to be 80.
- The offline value reader checks metadata and value replies in this order:
  1. transport failure (`kern_return != 0`);
  2. returned output count must be exactly 80;
  3. SMC result code;
  4. metadata size 1..=32 and nonzero data type, then payload copying.
- A zero count with a zero-initialized output is `InvalidResponseSize { size: 0 }`, not a 0%
  reading. A real zero byte is accepted only when the returned count is exactly 80. Short
  (79), oversized (81), and zero counts are tested directly on both decoders. Metadata
  tests also cover 1024. The recording fake exercises a short first reply and short,
  oversized and zero-length second replies. A second-step failure returns no partial
  value and causes no third call.
- Every request includes `input_size = 80` and `output_capacity = 80`. Each call constructs a
  fresh request, so capacity is never reused or increased. The staged request must set
  the local in/out count to 80 before each `IOConnectCallStructMethod` call, keep the buffer
  as a fixed `SmcKeyData` (80 bytes), read back the actual count, and never advertise a
  capacity larger than the allocation.

## Strict typed widths and physical bounds

- `smc_ui8_value` requires `data_type == ui8` and `data_size == 1`;
  `smc_ui16_value` requires `ui16` and `data_size == 2`; `smc_ui32_value` requires `ui32`
  and `data_size == 4`. Oversized buffers such as a 2-byte value labeled `ui8` are rejected
  rather than decoded. `smc_percent_value` only accepts an exact 1-byte `ui8` in 0..=100.
- Raw bytes remain available for unknown formats through `smc_byte_at`, which rejects any
  `data_size` outside 1..=32 and requires `index < data_size` and `index < 32` (the physical
  array length). A manually constructed `SmcValue` with `data_size = 33` and index 32 now
  returns `.None` instead of trapping, including in AddressSanitizer/UndefinedBehaviorSanitizer
  test runs.
- Limits: the multi-byte decoders' big-endian convention, percentage meaning, key presence,
  and byte order are community/test hypotheses only. The BRSC fixture is synthetic. A
  plausible number does not establish units, key meaning, or real sensor behavior.

## Resource ownership

Each disabled template takes a task send right first. If it is null, the probe
stops. It uses `IOServiceMatching("AppleSMC")` and immediately passes any non-null
dictionary to `IOServiceGetMatchingService`. That call consumes one reference even when
lookup fails. The matching dictionary stays a pointer. Main port 0 selects the default
without a separate `IOMainPort` acquisition.

The template opens type 0 at most once. It balances the additional `task_self_trap()`
reference with one `mach_port_deallocate` on every applicable path. It does not release
the process's original cached task reference. A successful connection is closed once
with `IOServiceClose`, and any matched service is released with `IOObjectRelease`.
The native path finishes cleanup before printing. Never retry a failed operation.

`resources.blood` is an earlier offline model. Its fake dictionary is a 32-bit ID, and
it simulates acquiring the dictionary before the task. Its unconsumed-dictionary case
tests ownership if the sequence changes. The native template avoids that branch.
The recording unit tests exercise this model; independent native-interface simulations
are needed to validate the template itself.

## Limits of the evidence

The default package has no general live transport. A denial, missing key, empty key and
malformed response have different meanings. Never seek elevated privileges in response.
The historical hypotheses below are not permissions or verified instructions.

## Key hypotheses from community reports

| Key | Hypothesis | Notes / source |
|---|---|---|
| `BRSC` | Real battery charge percentage (community report) | Present in Ventura-era key dump (SMCKit #48); data type/size must be read from READ_KEY_INFO, not assumed |
| `CH0B`, `CH0C`, `CHTE` | Legacy charge controls | [batt #152](https://github.com/charlie0129/batt/issues/152) reported zero-length entries on macOS 27 beta 8 |
| `BUIC`, `BBIF` | Battery charge key: arm64 vs Intel naming | batt `consts_arm64.go` / `consts_amd64.go` |
| `B0AC`, `B0AV`, `PPBR` | Battery current/voltage/power telemetry | batt `consts_arm64.go` |
| `bfD0`, `bfE0`, `bfF0` | Firmware upper/lower/activation keys | batt #152 reported privilege errors even for metadata on beta 8. The first two values reportedly use little-endian encoding. |

On macOS 27.3 build 26C62, static code-signature inspection showed the private
`com.apple.private.iokit.soc-limit` entitlement on Apple's `powerd` and `PowerUIAgent`.
This establishes its existence. The signature alone cannot establish access to an individual key.

## Routine offline verification (isolated scratch copy)

Use a clean copy of the project without caches. Leave all `.blood.in` templates disabled.

```sh
cd smc
blood check
blood lint
BLOOD_NO_VERDICT_CACHE=1 blood test
BLOOD_NO_VERDICT_CACHE=1 blood test --release
BLOOD_NO_VERDICT_CACHE=1 blood test --asan
BLOOD_NO_VERDICT_CACHE=1 blood test --ubsan
# Return to the root of the disposable copy. Avoid unfiltered root tests; use the scoped offline suite.
cd ..
blood check
blood lint
blood build clot.main -o ./clot-scratch
if nm -u ./clot-scratch | grep -E 'SMC|IOConnect|IOService|IOMainPort|IOObjectRelease|task_self_trap'; then
  echo "Unexpected diagnostic import" >&2
  exit 1
fi
blood test --list   # 20 monitor tests listed, not executed
```

## References

- macOS SDK, `IOKit/IOReturn.h` (IOKit return codes)
- https://github.com/charlie0129/batt/issues/152
- `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/IOKit.framework/Versions/A/Headers/IOKitLib.h`
- `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/mach/mach_init.h`
- `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/mach/mach_traps.h`
- https://github.com/hholtmann/smcFanControl/tree/master/smc-command
- https://github.com/charlie0129/gosmc
- https://github.com/charlie0129/batt/blob/master/docs/compatibility.md
- https://github.com/charlie0129/batt/tree/master/pkg/smc
- https://github.com/actuallymentor/battery/pull/485
- https://github.com/exelban/stats/tree/master/SMC
- https://github.com/FergusInLondon/SMCWrapper
- https://github.com/zackelia/bclm
- https://github.com/beltex/SMCKit/issues/48
