> **Historical record.** This document describes earlier builds and trials. Use [current charging and recovery guidance](../../charge-management.md) and [current tests](../../testing.md) for development. Links below refer to the [preserved source](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/battery-temperature.md).

# Battery temperature sources — Phase 13 investigation

> **27 December update:** [Phase 33](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/charge-management.md#battery-temperature)
> verified the pack path on one Mac and added a display fallback. Phase 39
> added a separate uniqueness check using `IOServiceGetMatchingServices`,
> `IOIteratorNext` and `IOIteratorIsValid` in the popover only. The investigation
> below records the earlier evidence and original four-symbol proposal.

**Status · 25 December 2026.** This note covers the Phase 13 item "Investigate a reliable, read-only battery temperature source" in the [roadmap](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/roadmap.md). **No live hardware read, SMC request, registry dump, root command or app launch was run for this note.** The evidence is the local macOS 27.3 SDK, Apple's published open-source PowerManagement code, and public project code and reports. Anything learned from another Mac or another OS build is labelled as such.

## Summary and recommendation

- **Apple's SDK specifies a type and unit for only one battery temperature key: the IOPowerSources key.** [`kIOPSTemperatureKey`](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details.blood#L147-L159) (`"Temperature"`) in the `IOPSGetPowerSourceDescription` dictionary is a `CFNumber` signed integer in degrees Celsius (`ps/IOPSKeys.h:474-484`). The header says Apple-defined power sources "will publish this key", but the same API's reference says not every key is present in every dictionary, and there is no per-key Apple documentation page or availability table. Actual Mac dumps cited below show the key missing from the IOPowerSources dictionary even when the battery registry has a temperature. The SDK also contains a second public `"Temperature"` constant, `kIOPMPSBatteryTemperatureKey`, which names the IOPMPowerSource registry property (`pwr_mgt/IOPM.h:582-584, 613`) but gives no type or unit.
- **Clot already implements the documented path correctly.** It reads IOPS `Temperature`, requires a non-floating `CFNumber`, accepts −40…100 °C, displays an integer with `°C`, and shows an em dash when the key is missing or invalid. It does not read temperature from the registry today.
- **Registry temperatures exist, but their type and unit are not documented, and the layout changed in macOS 27.** The registry property name `Temperature` is a public SDK constant (`kIOPMPSBatteryTemperatureKey`), with no type or unit in the header; `VirtualTemperature` is not in the SDK headers at all. Apple's open-source `AppleSmartBattery` driver, which is not the shipped macOS binary, shows that the top-level `Temperature` property is in SmartBattery format (0.1 K, deci-Kelvin) on macOS and `VirtualTemperature` is centi-°C on Apple silicon. Live community captures agree. On macOS 27, however, the top-level temperature keys are reported gone from `AppleSmartBattery`; at least two independent projects read a centi-°C `Temperature` from the `AppleSmartBatteryPack` node's `BatteryData` dictionary instead. One report on macOS 27.2.1 found no temperature key in the `AppleSmartBattery`/`IOPMPowerSource` entry at all.
- **The unit trap is real and cannot be caught by range checks.** The name `Temperature` means 0.1 K at the `AppleSmartBattery` root and hundredths of a degree Celsius inside `AppleSmartBatteryPack` → `BatteryData`. Raw `3061` is 32.95 °C under the first rule and 30.61 °C under the second; both look plausible. Raw `2830` is 9.85 °C or 28.30 °C. Magnitude heuristics and a −40…100 °C plausibility check cannot disambiguate them.
- **SMC is not a candidate for Clot.** The [Phase 3B.3 diagnostic](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/smc/README.md#phase-3b3-result--2026-12-24-141152-utc) found `CHTE`, `CH0B` and `CH0C` "not found" and `bfD0`, `bfE0` and `bfF0` denied (`kIOReturnNotPrivileged`) on the unprivileged path on this M4 running macOS 27.3. Community reports say the macOS 27 charge keys stay gated even for root. Clot's boundary excludes SMC, root and privileged helpers.
- **Other interfaces do not answer the question.** `ProcessInfo.thermalState` is system thermal pressure (nominal, fair, serious, critical), not a temperature and not battery-specific. HID environmental temperature is an environmental-sensor usage, not an internal battery reading. IOReport, `powermetrics` and private frameworks are private or privileged and outside Clot's boundary.

**Options.** **(a)** Keep IOPowerSources `Temperature` plus the em dash only, with no registry fallback. **(b)** Add the narrow, fail-closed registry fallback defined by the fixed per-source rules below. **(c)** Defer (b) pending one supervised, owner-approved, read-only observation on the target Mac, then choose (a) or (b) using the decision gate.

**Recommendation: (c), then (a) or (b).** Do not add a registry temperature fallback from desk research alone. Keep IOPowerSources `Temperature` plus the em dash as the shipping behavior. The desk investigation is complete; the remaining step under (c) is **one supervised, unprivileged, read-only observation** on the tested Mac16,12 running macOS 27.3 (26C62) — with the owner's explicit approval and with no SMC, root, service open or write — to establish which nodes and keys actually exist there before any fallback is merged. If it confirms a path and unit in the fixed table, implement (b) under [Conditional implementation plan](#conditional-implementation-plan-if-observation-confirms-it). If it shows only the IOPS `Temperature` key, or if no supervised observation is scheduled, choose (a), keep the dash behavior and close the item as documented-key-only.

The counterargument is that a fallback can only add coverage and falls back to a dash when keys are gone. That is true for a missing key. It is not true for a key whose unit changed, because a key name reused with a different scale produces a plausible wrong number. Given that `Temperature` already carries two different units in two nodes and moved between macOS releases, a person should see the first live values on the target Mac before Clot displays registry-derived temperatures as current.

## Current Clot behavior

`details_snapshot` reads IOPowerSources, requires exactly one internal battery with `Is Present` true, and calls `details_from_description` ([details.blood:28-63](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details.blood#L28-L63)). There:

- `read_iops_temperature` looks up `"Temperature"` in the battery description, requires a `CFNumber` that is not floating-point, reads it as `SInt64`, and accepts it only if `temperature_in_range` holds ([details.blood:147-172](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details.blood#L147-L172)). Missing, wrong-type, lookup-failed, floating-point and out-of-range values all return `None`.
- `BatteryDetails.temperature` is `Option<i64>` in degrees Celsius, displayed as `"${value} °C"` or `—` ([details_model.blood:14-26](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details_model.blood#L14-L26), [details_model.blood:80-85](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details_model.blood#L80-L85)). The accepted range is −40…100 °C; accepted values (0 and −40 °C) and formatting are tested in [details_model_tests.blood:28-33](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details_model_tests.blood#L28-L33), and out-of-range values (101 and −41 °C) and the em dash in [details_model_tests.blood:49-62](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details_model_tests.blood#L49-L62).
- The `AppleSmartBattery` registry fallback exists only for health and cycles. `read_registry_fallback` returns immediately unless `CycleCount` or the `BatteryData` capacity estimate is needed, checks `BatteryInstalled`, and reads only `CycleCount`, `FullChargeCapacity` and `DesignCapacity` ([details.blood:174-260](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details.blood#L174-L260)). It is never consulted for temperature today, and its early return means a temperature fallback would have to be added to its inputs.
- The preview FFI allowlist already contains `IOServiceMatching`, `IOServiceGetMatchingService`, `IORegistryEntryCreateCFProperty` and `IOObjectRelease` ([package.blood:162-166](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/package.blood#L162-L166)). No temperature code opens a service, invokes an SMC method, or uses a private framework.
- The documented boundary is: read health, cycles and temperature from IOPowerSources; use `AppleSmartBattery` only for missing health or cycles; "The registry layout may vary between hardware and OS versions." ([charging-architecture.md:431-436](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/charging-architecture.md#L431-L436)). The user guide says **Temperature** uses °C and a dash means unavailable ([menubar/README.md:646-647](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md#L646-L647)). Temperature is not stored in History ([menubar/README.md:170-190](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md#L170-L190)).

### The documented key: exact SDK text

Local SDK: `xcrun --show-sdk-path` reports `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk`, which resolves to `/Library/Developer/CommandLineTools/SDKs/MacOSX27.3.sdk`; `xcrun --show-sdk-version` is 27.3. Headers were read through `IOKit.framework/Headers/`, a symlink to `Versions/Current/Headers` that resolves to `Versions/A/Headers/`. `ps/IOPSKeys.h:474-484`:

```c
/*!
 * @define      kIOPSTemperatureKey
 * @abstract    CFDictionary key for the current power source's temperature.
 * @discussion
 *              <ul>
 *              <li> Apple-defined power sources will publish this key.
 *              <li> For power source creators: Providing this key is RECOMMENDED.
 *              <li> Type CFNumber kCFNumberIntType (signed integer) - units are C
 *              </ul>
 */
#define kIOPSTemperatureKey                         "Temperature"
```

That is the complete public specification for the IOPS key: key `"Temperature"`, signed integer `CFNumber`, degrees Celsius, expected from Apple-defined power sources and recommended for third-party power sources. There is no stated availability by macOS version, no Apple silicon versus Intel statement, and no accuracy or refresh-rate statement.

Two qualifications in the same header set:

- `IOPSGetPowerSourceDescription` says: "See the C-strings defined in IOPSKeys.h for specific keys into the dictionary. Don't expect all keys to be present in any dictionary. Some power sources, for example, may not support the "Time Remaining To Empty" key and it will not be present in their dictionaries." (`ps/IOPowerSources.h:289-305`, quote at lines 293–295).
- The header also defines `kIOPSCommandSendCurrentTemperature` ("Send Current Temperature"), a UPS command whose argument is "temperature in degrees deciKelvin" (`ps/IOPSKeys.h:247-256`). That is a different constant, for a different direction and unit. It does not describe the power-source dictionary key.

Apple's documentation site has no dedicated page for `kIOPSTemperatureKey`: `https://developer.apple.com/documentation/iokit/kiopstemperaturekey` returned 404 on 25 December 2026. The `IOPSKeys.h` page ([developer.apple.com/documentation/iokit/iopskeys_h](https://developer.apple.com/documentation/iokit/iopskeys_h)) returns 200 but its content contains no `Temperature` entry; its abstract only repeats the header's first paragraph. The SDK header is therefore the authoritative public documentation for the IOPS key.

The registry property name has a separate public constant. `pwr_mgt/IOPM.h:582-584` introduces "IOPMPowerSource class descriptive strings" and says "Power Source state is published as properties to the IORegistry under these keys." Line 613 reads:

```c
#define kIOPMPSBatteryTemperatureKey                "Temperature"
```

The header gives the key name only. It states no type, no unit, no node class name (it names `IOPMPowerSource`; `AppleSmartBattery` does not appear in `IOPM.h`) and no availability by OS or hardware. The header comment says most constants in `IOPM.h` "are deprecated or for Apple internal use only, and are not elaborated on in headerdoc" (`IOPM.h:39`). `VirtualTemperature` does not appear in the IOKit headers of the local 27.3 SDK. The registry key name is therefore public; the 0.1 K and centi-°C encodings are not documented there.

## Candidate sources

| Source | How it is read | Unit and availability evidence | Public / read-only status | Main risk | Verdict |
| --- | --- | --- | --- | --- | --- |
| IOPowerSources `Temperature` (`kIOPSTemperatureKey`) | `IOPSGetPowerSourceDescription` dictionary; already in Clot | Signed integer °C (SDK header). Apple says Apple-defined sources will publish it, while the API warns keys may be absent. Missing in 2022 Mac dumps; not observed via the public path on one macOS 27 Mac | Public, documented, read-only. Clot already calls it | May be absent, leaving the dash; whole degrees only | **Keep as the primary and only shipping source** |
| `AppleSmartBattery` root `Temperature` | `IORegistryEntryCreateCFProperty` via existing `DetailSys` | Key name is the public SDK constant `kIOPMPSBatteryTemperatureKey` (`pwr_mgt/IOPM.h:613`); type and unit are not in the header. 0.1 K (deci-Kelvin) comes from Apple's open-source driver (not the shipped binary) and live paired readings. Reported absent at the root on macOS 27 | Readable through public IOKit; key name public, type and unit undocumented; no Apple compatibility guarantee | Silent unit error if read as centi-°C; key moved or gone in macOS 27 | Candidate for (b) on pre-27 Intel and Apple silicon only, with exact deci-K conversion, if observed |
| `AppleSmartBattery` root `VirtualTemperature` | Same | Centi-°C (hundredths of a degree Celsius); Apple silicon only in Apple's open-source driver; confirmed by live paired readings. Key name is not in the SDK headers. Reported absent at the root on macOS 27 | Readable through public IOKit; key name, type and unit undocumented; no Apple compatibility guarantee | Same; absent on Intel; moved in macOS 27 | Candidate for (b) on pre-27 Apple silicon, cross-checked against `Temperature`, if observed |
| `AppleSmartBatteryPack` → `BatteryData` → `Temperature` | Match `AppleSmartBatteryPack`, read `BatteryData`, read direct key `Temperature` | Centi-°C per three independent projects; two report live values on macOS 27.0.1 and 27. Not verified on Mac16,12 or macOS 27.3 | Read-only IOKit registry property; node, nested key and unit undocumented; no Apple compatibility guarantee | Node may not exist or may differ; `BatteryData` also holds historical lifetime temperatures; not yet observed on this Mac | **Leading candidate for (b) on macOS 27, conditional on the supervised observation** |
| `BatteryData` → `LifetimeData` temperature fields | Nested dictionary in `BatteryData` | Historical pack statistics (for example average, minimum, maximum), not live temperature | Same registry; values are lifetime data | Stale or unrelated values look like a plausible temperature | **Reject** |
| SMC keys (`TB0T`, `TB1T`, `TB2T` for temperature; `CHTE`, `CH0B`, `CH0C`, `bf*` tested by Clot) | AppleSMC user client | Clot's unprivileged probe of six charge and limit keys: three "not found", three denied. Community: charge keys gated even for root on macOS 27. Temperature keys would use the same AppleSMC client | Requires AppleSMC connection; diagnostics disabled and isolated; root or helper excluded by Clot's boundary | Privilege, availability, policy | **Reject** |
| `ProcessInfo.thermalState` | Foundation property | Enum: nominal, fair, serious, critical; "the current thermal state of the system" | Public, read-only | It is thermal pressure, not a temperature, and not battery-specific | **Not a battery temperature source** |
| HID environmental temperature | IOHID sensor usage `kHIDUsage_Snsr_Environmental_Temperature` | Environmental sensor usage page; no evidence of internal battery temperature | Public HID API would add a new subsystem | External or accessory sensors only; new FFI | **Not suitable** |
| IOReport, `powermetrics`, private frameworks | Private or root-only interfaces | Not reviewed as candidates | Outside Clot's public/read-only boundary | Privilege, entitlement, private API | **Reject** |
| `ioreg` command-line text parsing | Spawn process and parse text | Community tools had to fix parsing when macOS 27 changed the output | Adds process execution and text parsing | The underlying layout change still breaks it; Clot can read CF properties directly | **Reject** |

## Detailed findings

### IOPowerSources `Temperature`

Apple's header is the only public contract and Clot already follows it. The open question is presence.

- Netdata's macOS power collector reads exactly this key from the IOPS description, converts the integer to millidegrees Celsius, and only creates the battery temperature chart when the key is present: `ps->has_temperature = cf_dictionary_get_int64(desc, CFSTR(kIOPSTemperatureKey), &temperature_c)` (the key read and assignment are at [macos_power.c:342-350](https://github.com/netdata/netdata/blob/master/src/collectors/macos.plugin/macos_power.c#L342-L350), assignment at line 345). Its integration guide describes battery temperature metrics as available "when exposed by macOS" ([macos.md](https://github.com/netdata/netdata/blob/master/src/collectors/macos.plugin/integrations/macos.md)).
- A 2022 Hammerspoon dump of `hs.battery._report()` on an Apple silicon 16-inch MacBook Pro (M1 Pro, macOS 12.3) shows the complete `_powerSources` IOPS dictionary without a `Temperature` key, while the same dump's `_appleSmartBattery` dictionary contains `Temperature = 2957` and `VirtualTemperature = 2250` ([Hammerspoon PR #3200, first hardware report](https://github.com/Hammerspoon/hammerspoon/pull/3200)). The Intel 16-inch MacBook Pro report in the same PR (macOS 11.6) likewise has `Temperature = 3023` in `_appleSmartBattery` and no `Temperature` in `_powerSources`. These dumps are from 2022 and macOS 11–12, not macOS 27, but they show the documented key is not always published in practice.
- On macOS 27, adjacent evidence points the same way. In the owner's follow-up comment on [small-matter issue #11](https://github.com/computeaholic/small-matter/issues/11) (26 October 2026), a measurement on a Mac16,5 (M4 Max) running macOS 27.0.1 is summarized: the sandbox-compatible public path provided voltage, current, power, percentage, AC state, health and cycles, but "battery temperature was not observed through the sandbox-compatible path". The same comment says a direct (non-sandboxed) build could use an AppleSMC path; that path is not available to Clot. Sandboxing may be part of that result, so it does not prove the key is absent without a sandbox.
- In the first comment (the "Implementation plan", findings 1–4) on [Lastre issue #63](https://github.com/xleon/Lastre/issues/63), a 21 December 2026 check on macOS 27 recorded that the IOPS description for the internal battery did not include `BatteryHealth` or `BatteryHealthCondition`, even though the header describes them as published by Apple-defined power sources. That is about health keys, not temperature, but it confirms that the header's "will publish" wording is not a reliable availability guarantee on current macOS.

No source reviewed here shows a targeted, non-sandboxed read of `IOPSGetPowerSourceDescription` on macOS 27.3 or on Mac16,12. Whether this Mac's IOPS dictionary contains `Temperature` is **unverified**.

### AppleSmartBattery registry properties

#### What Apple's open-source driver does

Apple publishes the `AppleSmartBattery` driver source in [`apple-oss-distributions/PowerManagement`](https://github.com/apple-oss-distributions/PowerManagement). The references below are pinned to commit `d415e45501842834a280930c3eed9186544a67f0` (`PowerManagement-1846.0.25.0.1`, 16 October 2025).

`AppleSmartBattery.h:32-33` defines the platform macros:

```c
#define TARGET_OS_OSX_X86   (TARGET_OS_OSX && !TARGET_CPU_ARM64)    // Non-Apple Silicon Mac platforms
#define TARGET_OS_OSX_AS    (TARGET_OS_OSX && TARGET_CPU_ARM64)     // Apple Silicon Mac platforms
```

`AppleSmartBattery.cpp:1523-1536` handles the two temperature commands. The excerpt follows; the `#if TARGET_OS_IPHONE || TARGET_OS_OSX_AS` block continues after line 1536 and closes at line 1641:

```cpp
    case kBTemperatureCmd:
        // OSX historically uses SmartBattery format directly. On other
        // platforms we publish in centi C.
#if !TARGET_OS_OSX
        val = (uint32_t)((val64 * 100) >> 16);
#endif // !TARGET_OS_OSX
        SET_INTEGER_IN_PROPERTIES(_TemperatureSym, val, 4);
        break;

#if TARGET_OS_IPHONE || TARGET_OS_OSX_AS
    case kBVirtualTemperatureCmd:
        val = (uint32_t)((val64 * 100) >> 16);
        SET_INTEGER_IN_PROPERTIES(_VirtualTemperatureSym, val, 4);
        break;
// [...] lines 1537-1640 omitted; the #if block closes at line 1641 with #endif
```

Read with the comments, on macOS (`TARGET_OS_OSX`) the root `Temperature` property is published "in SmartBattery format directly" with no centi-C conversion; SmartBattery format for a temperature is 0.1 K. On Apple silicon macOS (`TARGET_OS_OSX_AS`) the root `VirtualTemperature` property is published after conversion to centi-C. On Intel macOS only `Temperature` is compiled in; the virtual command is inside the `TARGET_OS_IPHONE || TARGET_OS_OSX_AS` block. `kBTemperatureCmd` is command `0x08`, a word read (`AppleSmartBatteryCommands.h:81`).

The 0.1 K unit is the Smart Battery data format. The mainline Linux SBS battery driver states it directly: "sbs provides battery temperature in 0.1K so convert it to 0.1°C", subtracting `TEMP_KELVIN_TO_CELSIUS` = 2731 ([Linux `sbs-battery.c:728, 753-756`](https://github.com/torvalds/linux/blob/master/drivers/power/supply/sbs-battery.c#L753-L756)). The conversion is `°C = raw / 10 − 273.15`.

This is strong evidence for the units, but not a public API contract. The key name `Temperature` is a public SDK constant (`kIOPMPSBatteryTemperatureKey`, `pwr_mgt/IOPM.h:613`) for IOPMPowerSource registry properties, but the header gives no type or unit, and `VirtualTemperature` is not in the SDK headers at all. The open-source driver is not the shipped macOS binary, and the header gives no guarantee that the property exists or keeps this encoding across hardware and OS versions.

#### Observed values and units

The unit rules above match every live pair found in public reports. No SMC reading was taken for this note; the SMC values quoted in the third row are from the cited project's own report.

| Observed on | Root `Temperature` | Root `VirtualTemperature` | Unit-aware conversion | Naive `/100` on `Temperature` | Source |
| --- | ---: | ---: | --- | --- | --- |
| Apple silicon MacBook Pro (M1 Pro), macOS 12.3, 2022 | 2957 | 2250 | 22.55 °C and 22.50 °C | 29.57 °C (+7.0 °C) | [Hammerspoon PR #3200](https://github.com/Hammerspoon/hammerspoon/pull/3200) dump |
| Intel MacBook Pro 16-inch 2019, macOS 11.6, 2022 | 3023 | absent | 29.15 °C | 30.23 °C (+1.1 °C) | Same PR, Intel report |
| MacBook, 18 May 2026 (model and OS not stated; Apple silicon inferred from `VirtualTemperature` and SMC `TB*` keys) | 3061 | 3289 | 32.95 °C and 32.89 °C; independent apps showed 32.9 °C (coconutBattery) and 33/32/33 °C (SMC `TB0T`/`TB1T`/`TB2T`) | 30.61 °C (−2.3 °C) | [batt PR #132 review thread](https://github.com/charlie0129/batt/pull/132) |

The 2022 pairs are also a useful warning. In the M1 Pro dump the live root values agree with each other under the two unit-aware rules (22.55 °C versus 22.50 °C), while the same dump's `BatteryData` → `LifetimeData` contains `AverageTemperature = -26`, `MaximumTemperature = 41` and `MinimumTemperature = 13`. Those are pack lifetime statistics, not the current temperature, and must not be used as a live reading.

In the 2026 batt thread, the author of the `powerkit-go` helper wrote: "I naively assumed C for the raw values from the pack when in reality they're deci-K. I already have this fixed in v0.9.4." The batt maintainer had noticed the helper's 30.6 °C did not match coconutBattery's 32.9 °C. The helper's error is exactly the `/100` misread in the table.

#### macOS 27 layout changes

Multiple independent reports describe the same shift on macOS 27:

- **MacSai, merged 28 October 2026.** "On the tested Apple Silicon Mac running macOS 27.0.1, `AppleSmartBattery` no longer exposes `Temperature`, so the menu-bar metric shows no reading. The current value is available in `AppleSmartBatteryPack → BatteryData`." The change adds a battery-pack fallback, keeps `VirtualTemperature` as a later fallback, and treats the nested `BatteryData` reading as "hundredths of a degree Celsius, including readings below 10 °C." Validation on the affected Mac returned 30.59 °C and later 31.79 °C; the owner's review notes the fallback "rightly ignores the historical `LifetimeData` values" ([MacSai PR #254](https://github.com/iliyami/MacSai/pull/254), source in [`HardwareSensorNormalizer.swift:14-55, 88-103`](https://github.com/iliyami/MacSai/blob/main/Sources/MacCleanKit/SystemStats/HardwareSensorNormalizer.swift#L14-L55)). The service-class list is `AppleSmartBattery` then `AppleSmartBatteryPack`; the keys checked on each are `Temperature` and `VirtualTemperature` at the top level, then the same two keys directly inside `BatteryData`. Clot's fixed rules below cover only pack `BatteryData` → `Temperature`; a positive probe finding for `BatteryData` → `VirtualTemperature` on either service, or for `AppleSmartBattery` → `BatteryData` → `Temperature`, has no shipping rule here and requires a new review with its own unit evidence.
- **powerbar, merged 19 December 2026.** "Since macOS 27 the service has child nodes, so its own properties carry a `|` tree prefix, and the cell temperature exists only nested inside the pack child's `BatteryData`". After the fix the author reported "cell 32.4 °C" reading the nested `Temperature` as `/100` ([powerbar PR #2](https://github.com/XDGFX/powerbar/pull/2), [`powerbar.stream.py:293-312`](https://github.com/XDGFX/powerbar/blob/main/powerbar.stream.py#L293-L312)).
- **BatteryOptimizer_for_Mac, issue opened 19 October 2026 on Darwin 27.0.** The reporter says `VirtualTemperature` is no longer a top-level flat property and now appears only nested inside a `BatteryData` dictionary on a child node; its `get_battery_temperature` reads `VirtualTemperature` from ioreg and rounds it with `(temperature + 5) / 100` ([issue #91](https://github.com/js4jiang5/BatteryOptimizer_for_Mac/issues/91), [`battery.sh:928-940`](https://github.com/js4jiang5/BatteryOptimizer_for_Mac/blob/main/battery.sh#L928-L940)). The maintainer replied that macOS 27 removed the `CHTE` charge key and that this project is no longer maintained after macOS 27.
- **Hammerspoon2, issue on 11 December 2026, Mac14,5, macOS 27.2.1.** A probe against `IOPMPowerSource` (matching an `AppleSmartBattery` entry) found `AppleRawCurrentCapacity`, `AppleRawMaxCapacity` and `DesignCapacity` only inside `BatteryData` at the top level absent. "`temperature` is also `null` ... Neither the top level nor `BatteryData` has a key with "Temperature" in its name, so this entry has no temperature to read." ([Hammerspoon2 issue #611](https://github.com/Hammerspoon/Hammerspoon2/issues/611)). This is consistent with the temperature having moved to the separate battery-pack entry, but that report did not query the pack entry.
- **Lastre, 21 December 2026, macOS 27.** In the first comment (the "Implementation plan", findings 1–4) on [Lastre issue #63](https://github.com/xleon/Lastre/issues/63), a separate project recorded that `DesignCapacity`, `NominalChargeCapacity`, `AppleRawMaxCapacity` and `FullChargeCapacity` are no longer at the root of `AppleSmartBattery` and appear only inside `BatteryData`, while `CycleCount` and `DesignCycleCount9C` remain at the root; the same comment records that IOPS omitted the health keys.

None of these reports names Mac16,12 or macOS 27.3 (26C62). They establish that the top-level layout is not stable into macOS 27 and that the pack path is the best-supported current candidate. They do not establish what this Mac exposes.

#### How community projects read it

- **Stats** reads root `Temperature` as a Double divided by 100.0, then falls back to `AppleSmartBatteryPack` → `BatteryData` → `Temperature` divided by 100.0, then to SMC `TB1T`/`TB2T` averaged ([exelban/stats `Modules/Battery/readers.swift:231-254`](https://github.com/exelban/stats/blob/master/Modules/Battery/readers.swift#L231-L254)). The pack fallback and scale match the macOS 27 evidence. The root `Temperature` division is the deci-K misread: at the batt pair it would report 30.61 °C instead of 32.95 °C.
- **MacSai** uses a magnitude heuristic on root and pack top-level numbers: `raw >= 1_000` → `/100`, `raw > 120` → `/10`, else raw, then accepts `> 0` and `<= 120` ([`HardwareSensorNormalizer.swift:88-103`](https://github.com/iliyami/MacSai/blob/main/Sources/MacCleanKit/SystemStats/HardwareSensorNormalizer.swift#L88-L103)). That heuristic would read batt's root `Temperature = 3061` as 30.61 °C instead of 32.95 °C. For `BatteryData` it does not infer scale: it divides by 100 and its comment says "Do not infer its scale from magnitude: 800 means 8°C" (`HardwareSensorNormalizer.swift:41-50`).
- **powerbar** reads `Temperature` from either the top level or the nested pack dictionary and divides by 100 ([`powerbar.stream.py:298-312`](https://github.com/XDGFX/powerbar/blob/main/powerbar.stream.py#L298-L312)). On macOS 27 this lands on the pack value. It would misread a pre-27 root `Temperature`.
- **Netdata** uses only the documented IOPS key ([`macos_power.c:342-350`](https://github.com/netdata/netdata/blob/master/src/collectors/macos.plugin/macos_power.c#L342-L350), assignment at line 345).

The pattern is clear: projects that choose one fixed conversion and apply it to both nodes get one era wrong. Clot should attach a unit to a node and key, never to the key name alone.

### SMC keys

Clot's earlier unprivileged diagnostic is the relevant local evidence. On the M4 running macOS 27.3 (26C62), `CHTE`, `CH0B` and `CH0C` metadata returned SMC result `0x84` ("not found"); `bfD0`, `bfE0` and `bfF0` returned `kIOReturnNotPrivileged`; no value was requested ([smc/README.md:35-58](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/smc/README.md#L35-L58)). The templates remain disabled, exclude root and scan nothing ([smc/README.md:6-33](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/smc/README.md#L6-L33)).

Community evidence agrees that macOS 27 gated the charge keys. batt's compatibility notes say that from macOS 27 Developer Beta 4 the legacy and firmware-limit keys return `kIOReturnNotPrivileged` "even to root"; its issue report says the same gate applies to the `AppleSmartBattery` smart-battery control channel for writes while reading remains allowed ([batt compatibility](https://github.com/charlie0129/batt/blob/master/docs/compatibility.md), [batt issue #152](https://github.com/charlie0129/batt/issues/152)). batt uses PowerUIAgent or an adapter backend instead, both beyond Clot's read-only boundary.

SMC keys such as `TB0T`, `TB1T` and `TB2T` appear in community tools as battery or enclosure temperature sensors; the 2026 batt report shows them matching the registry values. Clot's own unprivileged probe did not test those temperature keys: it tested the six charge and limit keys listed above (`CH0B`, `CH0C`, `CHTE`, `bfD0`, `bfE0`, `bfF0`), which returned "not found" or `kIOReturnNotPrivileged`. Temperature keys would be reached through the same AppleSMC user client, which Clot's boundary excludes from the monitor and allows only in separately approved, disabled diagnostics. The policy exclusion plus the probe's unprivileged-access results make SMC not a usable source for this item.

### Other interfaces

- **`ProcessInfo.thermalState`** is public Foundation API. Apple documents the property as "The current thermal state of the system" and the enum as "Values used to indicate the system's thermal state", with `nominal`, `fair`, `serious` and `critical` ([thermalState](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property), [ProcessInfo.ThermalState](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum)). It is thermal pressure feedback, not a temperature, and applies to the system rather than the battery. The small-matter follow-up and the Lastre implementation plan both treat thermal state separately from battery temperature. It cannot fill the temperature row.
- **HID environmental temperature.** The SDK's `IOHIDUsageTables.h:1813` defines `kHIDUsage_Snsr_Environmental_Temperature` on the environmental sensor usage page. That usage is for environmental sensors, not an internal battery temperature reading. No reviewed source shows a Mac exposing battery temperature through it, and using IOHID would add a new subsystem and FFI for no established gain.
- **IOReport, `powermetrics` and private frameworks** are private or need elevated privileges. They are outside Clot's public/read-only boundary.
- **`ioreg` text output or `system_profiler`** would add a child process and text parsing. Clot already reads registry properties directly through IOKit, so it does not need the command-line text format; the macOS 27 reports show that the layout underneath, not just the text, is what changed.

## Unit pitfalls and fail-closed design

### Why a range check cannot catch a unit error

The same integer can be a plausible temperature under either unit:

| Raw integer | As 0.1 K (deci-Kelvin): `raw/10 − 273.15` | As hundredths °C (centi-°C): `raw/100` | Does it pass −40…100 °C? |
| ---: | ---: | ---: | --- |
| 2830 | 9.85 °C | 28.30 °C | Both |
| 2957 | 22.55 °C | 29.57 °C | Both |
| 3030 | 29.85 °C | 30.30 °C | Both |
| 3061 | 32.95 °C | 30.61 °C | Both |
| 3300 | 56.85 °C | 33.00 °C | Both |
| 800 | reject (80 K is not a battery temperature) | 8.00 °C | Only centi-°C is plausible |

The deci-Kelvin values for −40…100 °C are integers 2332…3731. The centi-°C values for 23.32…37.31 °C are the same integers. The two scales completely overlap over the ordinary warm-battery range. The `/100` approximation happens to agree with the deci-K conversion only near raw 3035 (30.35 °C); the error is 0.09 °C per raw unit away from that point and changes sign. A value check, a "looks like room temperature" check, or a difference between two nearby readings cannot tell the units apart. Only the node and key provenance can.

### Fixed per-source rules (for the conditional fallback)

Each candidate has one fixed converter. No converter is tried on a value from another node, and no unit is chosen from the value's magnitude.

| Priority | Source (exact path) | Raw unit | Accepted raw integer | Integer °C for display | Notes |
| ---: | --- | --- | --- | --- | --- |
| 1 | IOPS description `Temperature` | °C | −40…100 | value unchanged | Documented; already implemented |
| 2 | `AppleSmartBatteryPack` → `BatteryData` → `Temperature` | centi-°C | −4000…10000 | `floor((raw + 50) / 100)` with floor division | Only the direct key, never `LifetimeData`; macOS 27 candidate; `−4000` → −40, not −39 |
| 3 | `AppleSmartBattery` → `Temperature` | 0.1 K (deci-Kelvin) | 2332…3731 | `floor((raw − 2727) / 10)` with floor division | Exact conversion of `raw/10 − 273.15` rounded half up; pre-27 Intel and Apple silicon |
| 4 | `AppleSmartBattery` → `VirtualTemperature` | centi-°C | −4000…10000 | `floor((raw + 50) / 100)` with floor division | Pre-27 Apple silicon only |

Examples for the table: pack `3059` → 30.59 °C → **31 °C**; pack `800` → **8 °C**; root `Temperature = 3061` → **33 °C**; root `Temperature = 2957` → **23 °C**; root `VirtualTemperature = 2250` → **23 °C** (22.50 °C, rounded half up); `VirtualTemperature = 3289` → **33 °C**. Both integer formulas use floor division, not truncation toward zero: centi-°C raw `−4000` gives `floor((−4000 + 50) / 100)` = `floor(−39.5)` = **−40** (truncation would give −39), and deci-K raw `2726` gives `floor((2726 − 2727) / 10)` = `floor(−0.1)` = **−1** (with `2727` → 0). The deci-K formula is the integer form of rounding `raw/10 − 273.15` half up. The existing `temperature_in_range` check stays as a final guard.

Only the four paths in this table may ship. The probe also checks `AppleSmartBattery` → `BatteryData` → `Temperature` and `AppleSmartBatteryPack` → `BatteryData` → `VirtualTemperature` for completeness, because other projects read them, but no unit rule is established here for either path. A positive finding on any unlisted path stops implementation and requires a new review with its own unit evidence.

### Fail-closed rules

1. **IOPS wins when valid.** If IOPS `Temperature` is present, integral and in range, use it and do not consult the registry. Registry values never override a valid documented reading.
2. **Registry only fills a missing or invalid IOPS temperature.** It is reading the same single present internal battery already selected from IOPS; keep the existing `BatteryInstalled` gate on `AppleSmartBattery` before trusting any registry temperature.
3. **Type is strict.** Only a `CFNumber` that is not floating-point, read as `SInt64`, is accepted. A float, string, Boolean, dictionary or absent value is not a temperature. This reuses `read_integer_value` ([details.blood:161-172](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details.blood#L161-L172)). If a node stores the value as a float on the target Mac, the result is the dash, not a conversion.
4. **Bounds apply to the raw integer in its own unit**, before conversion, and again to the rounded °C result.
5. **Cross-check available registry candidates on exact converted values.** If more than one registry candidate (priority 2–4) yields a valid value, convert each with its own rule to an exact value in hundredths of a degree Celsius: centi-°C raw as `raw`, deci-K as `10 × raw − 27315` (for example `3061` → 3295 = 32.95 °C). If any pair differs by more than 100 hundredths (1.00 °C), fail closed to the dash. Compare exact values, not the rounded integers shown in the UI: `3050` (30.50 °C, displays 31 °C) and `3151` (31.51 °C, displays 32 °C) differ by 1 °C in display integers but by 1.01 °C exactly, which must be rejected. Agreement within 1.00 °C means the two encodings describe the same temperature, as in the 2957/2250 (22.55 vs 22.50 °C) and 3061/3289 (32.95 vs 32.89 °C) pairs. Priority order only decides which value is reported when they agree; it never overrides a disagreement.
6. **No heuristics.** No unit inference from magnitude, no fallback to "nearest plausible scale", no averaging of disagreeing candidates, no partial decimals, no reuse of a previous reading. Missing, ambiguous or inconsistent means `None` and the existing em dash.
7. **Only direct keys.** For the pack path read `BatteryData` → `Temperature` only. Never read `LifetimeData`, `AverageTemperature`, `MinimumTemperature` or `MaximumTemperature` as current values.
8. **Only the fixed table ships.** Paths and units not listed in the fixed per-source rules never ship. A positive finding on another path — for example `AppleSmartBattery` → `BatteryData` → `Temperature`, or `VirtualTemperature` inside either service's `BatteryData` — is recorded as a finding and requires a new review with its own unit evidence; do not add a speculative converter.

## Conditional implementation plan (if observation confirms it)

### Decision gate

Under (c), run the supervised observation described below first. The choices are (a) keep IOPS `Temperature` plus the dash only, (b) add the fixed-rule fallback, or (c) run the observation and then select (a) or (b) from this table:

| Observation on Mac16,12 / macOS 27.3 | Action |
| --- | --- |
| IOPS `Temperature` is present, integral and plausible; registry candidates absent or not needed | Choose (a). No code change. Close the item as documented-key-only |
| IOPS missing or invalid; `AppleSmartBatteryPack` → `BatteryData` → `Temperature` present as integral centi-°C, exactly one pack entry, and consistent across samples | Choose (b) with fixed priority 1–2 only. Other paths the probe reports do not ship; see Rule 8 |
| Root `Temperature` and/or `VirtualTemperature` present and integral, as on pre-27 Macs | Choose (b) with the fixed rules for the confirmed root keys and the cross-check. Other paths require a new review |
| Probe finds `AppleSmartBattery` → `BatteryData` → `Temperature`, or `BatteryData` → `VirtualTemperature` on either service | Record as a finding; no shipping rule exists. A new review with unit evidence is required before any use |
| Key present but float-typed, in an unexpected unit, or candidates disagree by more than 1.00 °C on exact conversions | Do not implement. Record the finding, show the dash, and revisit with a new review |
| `AppleSmartBatteryPack` cannot be matched with the existing `DetailSys` calls, or the probe count is not 0 or 1 | Stop. A new symbol or iterator in Clot would need its own review and is not part of this plan |

### Code shape if confirmed (not implemented here)

- Keep the existing `read_iops_temperature` unchanged as priority 1.
- Add pure conversion and validation functions to `details_model.blood` beside `temperature_in_range`: for example `temperature_deci_kelvin_to_celsius(raw: i64) -> Option<i64>` and `temperature_centi_celsius_to_celsius(raw: i64) -> Option<i64>`, returning `None` outside the raw bounds. These carry the only unit arithmetic and are tested without IOKit.
- Extend the registry read in `details.blood` (or add a sibling function) so that when IOPS temperature is missing, the existing `AppleSmartBattery` service is checked for root `Temperature` and `VirtualTemperature`, and a separately matched `AppleSmartBatteryPack` service is checked for `BatteryData` → `Temperature`. `read_registry_fallback` currently returns early when cycles and health are both present ([details.blood:179](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details.blood#L179)); a temperature need flag would have to be added. Reuse `copy_registry_property`, `read_integer_value`, `read_integer_key` and the existing release path. Release every `CFTypeRef` and `io_object_t`.
- Use only the four registry symbols already declared on `DetailSys`: `IOServiceMatching`, `IOServiceGetMatchingService`, `IORegistryEntryCreateCFProperty`, `IOObjectRelease`. `AppleSmartBatteryPack` would be matched with `IOServiceMatching(c"AppleSmartBatteryPack")` and `IOServiceGetMatchingService`, as MacSai's service-class matcher does with an iterator. That single-match call returns one service and cannot count pack entries or detect duplicates, so the probe adds a separately approved counting step outside Clot's allowlist (see the verification plan). If the probe finds more than one pack entry, stop; adding `IOServiceGetMatchingServices` and an iterator to Clot would be new FFI and a separate review. The single present internal battery already required by `details_snapshot` is the precondition but does not prove a unique pack entry. Only paths in the fixed per-source rules may ship.
- `BatteryDetails.temperature` stays `Option<i64>` °C. No UI string or preference change is required. The guide's "Temperature uses °C. A dash means the reading is unavailable" remains accurate. If a registry fallback ships, update [menubar/README.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md), [charging-architecture.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/charging-architecture.md) and the parenthetical in [CONTRIBUTING.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/CONTRIBUTING.md) to say that temperature also uses the registry fallback.

### Privacy and safety

- Read-only: two `IOServiceGetMatchingService` lookups and `IORegistryEntryCreateCFProperty` calls. No `IOServiceOpen`, no user client, no SMC, no root, no `sudo`, no helper, no private framework, no shelling out to `ioreg`, no network, no telemetry.
- No new persisted data. Temperature is not in History and this change would not add it. No serial numbers, identifiers, node names or raw dumps are logged, stored or committed.
- No new FFI symbols would be added; every call is already in the preview manifest, so no manifest change is expected. The build's existing import checks remain the boundary test.

### Offline test plan (synthetic values only)

| Test | Input | Expected |
| --- | --- | --- |
| IOPS valid | `Temperature = 29` (integer CFNumber) | 29 °C, registry not consulted |
| IOPS missing, pack fallback | IOPS absent; `AppleSmartBatteryPack` → `BatteryData` → `Temperature = 3059` | 31 °C |
| Pack cold reading | `BatteryData` → `Temperature = 800` | 8 °C, not rejected and not treated as 0.8 or 80 |
| Pack rounding boundary | `3249`, `3250`, `10049`, `10050` | 32, 33, out of range, out of range (raw bound 10000) |
| Pack negative boundary | `-4000`, `-4001` | −40 °C, rejected |
| Root `Temperature` (deci-K) | `3061`, `2957`, `3023` | 33, 23, 29 °C; never 31, 30, 30 from `/100` |
| Deci-K integer boundaries | `2332`, `3731`, `3732`, `2732`, `2727`, `2726` | −40, 100, rejected, 0, 0, −1 |
| Root `VirtualTemperature` | `2250`, `3289` | 23, 33 °C |
| Cross-check agrees | root `Temperature = 3061` and `VirtualTemperature = 3289` | 33 °C |
| Cross-check disagrees | root `Temperature = 3061` and `VirtualTemperature = 2830` | `None` (dash) |
| Pack versus root disagree | pack `3059` and root `VirtualTemperature = 2830` | `None` (dash) |
| Priority | IOPS `35`, pack `3240` | 35 °C |
| Wrong types | float CFNumber, CFString, CFBoolean, CFDictionary where an integer is required; `BatteryData` not a dictionary | `None` for that source; next candidate or dash |
| Lifetime data ignored | `BatteryData` with only `LifetimeData` averages/minima/maxima | `None`; never the lifetime values |
| All absent | no IOPS key, no pack, no root keys | `None` and display `—` |
| Service gate | `AppleSmartBattery` without `BatteryInstalled = true` | `None` |
| Ownership | CF objects and io objects released on success and failure paths | Covered by existing ownership pattern and code review |

None of the existing tests covers the registry functions. `details_model_tests.blood` contains only pure tests for `health_estimate` and formatting ([details_model_tests.blood:1-87](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details_model_tests.blood#L1-L87)); the registry functions in `details.blood` have no synthetic CF-dictionary tests today. The pure converter and formatting cases above belong in `details_model_tests.blood`. The registry extraction cases need a new test approach as part of the implementation: either a pure dictionary-extraction seam (a function that takes already-read typed values so tests use synthetic structs) or new CF test helpers that build synthetic CF dictionaries and numbers and call the registry parsing functions. That scaffolding does not exist yet and is not existing coverage. Run only the routine offline suite in `CONTRIBUTING.md`. No live battery test is part of this plan.

### Supervised live verification plan

This is the step that turns the conditional design into a verified change. It requires the Mac owner's explicit approval before it runs. It performs no SMC, root, service-open, write or charging operation.

1. **Approve and record.** Note the date, model, macOS build, SDK and approval. The approval must list every probe step, including the separately approved counting step below. Do not record serial numbers, hardware UUIDs, usernames or full registry dumps.
2. **Probe once, unprivileged.** Use a temporary, non-committed read-only probe (or an isolated local test harness) built from the four registry calls plus `CFNumberIsFloatType` and the existing CF/IOPS calls. Print only, for the single selected internal battery: whether IOPS `Temperature` is present, its CF type, integer/float class and value; for `AppleSmartBattery`: whether the service matched and `BatteryInstalled` is true, and for `Temperature` and `VirtualTemperature` present/absent, CF type, integer/float class and raw value; for `AppleSmartBatteryPack`: whether `IOServiceMatching("AppleSmartBatteryPack")` + `IOServiceGetMatchingService` returns a service, and whether `BatteryData` is a dictionary and contains direct `Temperature` and `VirtualTemperature` keys with their CF type, integer/float class and raw value; whether `BatteryData` contains temperature names under `LifetimeData` (presence only, values not treated as live). Also print presence for `AppleSmartBattery` → `BatteryData` → `Temperature` and `VirtualTemperature` in case those layouts appear.
3. **Count pack entries (separately approved probe-only step).** The four Clot calls cannot count `AppleSmartBatteryPack` entries. Under the same owner approval, and listed explicitly in it because it goes beyond the four-call allowlist, the disposable probe alone may count them with a read-only `ioreg -c AppleSmartBatteryPack` listing or a disposable `IOServiceGetMatchingServices` iteration, printing only the count (0, 1 or 2+). This step is never copied into Clot, the app manifest or the FFI allowlist.
4. **Sample more than once.** Take two or three readings at least a few minutes apart, without deliberately heating or stressing the battery. Raw values should move plausibly and stay consistent with each other under the unit-aware conversions.
5. **Convert and compare by hand first.** Apply the fixed unit rules from the table outside the app and compare IOPS with each registry candidate. Agreement within 1.00 °C on exact conversions (in hundredths of a degree Celsius, not rounded display values) between root `Temperature`, `VirtualTemperature` and pack `BatteryData.Temperature` is the strongest available cross-check without SMC. If SMC or another app is used as a reference, that is a separate owner decision outside this plan; Clot does not need it to fail closed.
6. **Pass criteria.** The confirmed path is in the fixed per-source rules, exists, is integer-typed, converts in range, is stable across samples, and agrees with any other confirmed registry path within 1.00 °C on exact conversions. If the pack path is used, the pack count is exactly one. Only then implement (b) for the confirmed fixed-table paths and have the owner check the popover shows the value and that a simulated missing/invalid case still shows the dash. Findings on unlisted paths (for example `BatteryData` → `VirtualTemperature`) are recorded for a new review and are not implemented under this plan.
7. **Failure or rollback.** Any unexpected key, unit or type, a pack count other than 0 or 1, or a disagreement beyond 1.00 °C on exact conversions stops the work and leaves the dash in place. Nothing is persisted, so rollback is a reversion of the code change; no hardware or charging state is involved.

## Verification limits and open questions

- **No live data for this Mac.** No IOPS read, registry read, SMC request or root command was run for this note. The tested Mac is Mac16,12, macOS 27.3 (26C62), arm64, with SDK 27.3. The cited macOS 27 reports are from other machines and builds: macOS 27.0.1 (Apple silicon; model not stated in the MacSai PR summary), macOS 27 (powerbar), Mac14,5 on macOS 27.2.1 (Hammerspoon2), Mac16,5 on macOS 27.0.1 (small-matter owner's follow-up comment, sandboxed), and various macOS 27 machines (Lastre's first comment). The May 2026 batt observation does not state its model or OS. None establishes the layout on 27.3 or Mac16,12.
- **Unverified on this Mac:** whether IOPS `Temperature` is present; whether the public `kIOPMPSBatteryTemperatureKey` property (`AppleSmartBattery` root `Temperature`) or `VirtualTemperature` exists; whether `AppleSmartBatteryPack` exists and is a class match for `IOServiceMatching("AppleSmartBatteryPack")`; the CF type (integer versus float) and raw value of each candidate key, including `AppleSmartBatteryPack` → `BatteryData` → `Temperature` and `VirtualTemperature`; whether `AppleSmartBattery` → `BatteryData` carries either key; how many `AppleSmartBatteryPack` entries exist; whether any registry values agree with IOPS.
- **Unverified across the macOS 13+ target:** the pack layout is only reported for macOS 27; pre-27 Apple silicon and Intel layouts are inferred from Apple's open-source driver and 2022 dumps; macOS 13–15 and 16 were not examined directly here. macOS 26 and earlier may use the root keys or may also have pack differences.
- **Open question for Apple:** why the public header says Apple-defined power sources "will publish" `kIOPSTemperatureKey` when common dumps omit it. There is no public answer in the reviewed sources; Clot treats the key as documented but optional.
- **Residual risk even after a positive observation:** the fallback remains an undocumented registry contract that can change in a future macOS update. With the fixed key/unit rules and the 1.00 °C exact cross-check, a removed key produces a dash and a changed type produces a dash. A key silently reused with a different unit on a Mac with no second candidate cannot be detected automatically; the first observation and future compatibility checks are the mitigation. This is the same limitation Clot already records for the `AppleSmartBattery` capacity fallback.
- **Out of scope:** temperature-based charging protection ([roadmap Phase 15](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/roadmap.md)) needs a reliable, continuously validated reading first and remains separate. This note does not recommend any action based on temperature.

## References

**Local files**

- Local SDK: `xcrun --show-sdk-path` (`/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk`) resolves to `/Library/Developer/CommandLineTools/SDKs/MacOSX27.3.sdk`. Headers were read under `IOKit.framework/Versions/A/Headers/`; the `Headers` entry is a symlink to `Versions/Current/Headers`, which resolves to `Versions/A/Headers/`.
  - `ps/IOPSKeys.h`: header 24–32, UPS command 247–256, key 474–484.
  - `ps/IOPowerSources.h`: 289–305.
  - `pwr_mgt/IOPM.h`: header note 35–39, IOPMPowerSource registry-property comment 582–584, `kIOPMPSBatteryTemperatureKey` 613 (name only; no type or unit).
  - `hid/IOHIDUsageTables.h`: 1813.
- Clot: [menubar/preview/details.blood](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details.blood), [details_model.blood](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details_model.blood), [details_model_tests.blood](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/details_model_tests.blood), [package.blood](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/preview/package.blood), [docs/charging-architecture.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/charging-architecture.md), [menubar/README.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/menubar/README.md), [smc/README.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/smc/README.md), [CONTRIBUTING.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/CONTRIBUTING.md), [docs/roadmap.md](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/roadmap.md).

**Apple and primary**

- Apple open source, PowerManagement commit `d415e45501842834a280930c3eed9186544a67f0`: [`AppleSmartBattery.cpp:1523-1536`](https://github.com/apple-oss-distributions/PowerManagement/blob/d415e45501842834a280930c3eed9186544a67f0/AppleSmartBatteryManager/AppleSmartBattery.cpp#L1523-L1536) (excerpt through line 1536; the conditional block closes at line 1641), [`AppleSmartBattery.h:32-33`](https://github.com/apple-oss-distributions/PowerManagement/blob/d415e45501842834a280930c3eed9186544a67f0/AppleSmartBatteryManager/AppleSmartBattery.h#L32-L33), [`AppleSmartBatteryCommands.h:81`](https://github.com/apple-oss-distributions/PowerManagement/blob/d415e45501842834a280930c3eed9186544a67f0/AppleSmartBatteryManager/AppleSmartBatteryCommands.h#L81).
- Apple: [IOPSKeys.h documentation page](https://developer.apple.com/documentation/iokit/iopskeys_h) (no `kIOPSTemperatureKey` entry; `kiopstemperaturekey` returns 404), [IOPowerSources.h documentation](https://developer.apple.com/documentation/iokit/iopowersources_h).
- Apple: [`ProcessInfo.thermalState`](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property), [`ProcessInfo.ThermalState`](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum).
- Linux mainline, [`drivers/power/supply/sbs-battery.c`](https://github.com/torvalds/linux/blob/master/drivers/power/supply/sbs-battery.c#L753-L756): Smart Battery temperature is 0.1 K.

**Community code and reports** (all accessed 25 December 2026)

- [charlie0129/batt PR #132 review thread](https://github.com/charlie0129/batt/pull/132): root `Temperature = 3061`, `VirtualTemperature = 3289`, coconutBattery 32.9 °C, SMC 33/32/33 °C; deci-K correction from the `powerkit-go` author. Model and OS are not stated; Apple silicon is inferred from `VirtualTemperature` and the `TB*` SMC keys. [batt compatibility notes](https://github.com/charlie0129/batt/blob/master/docs/compatibility.md) and [issue #152](https://github.com/charlie0129/batt/issues/152): macOS 27 SMC keys gated even for root.
- [iliyami/MacSai PR #254](https://github.com/iliyami/MacSai/pull/254) and [`HardwareSensorNormalizer.swift`](https://github.com/iliyami/MacSai/blob/main/Sources/MacCleanKit/SystemStats/HardwareSensorNormalizer.swift#L14-L55): macOS 27.0.1 pack fallback, hundredths of °C, 30.59 °C and 31.79 °C on the affected Mac; keys and service classes at lines 14–24, fallback at lines 26–55, magnitude heuristic at lines 88–103.
- [XDGFX/powerbar PR #2](https://github.com/XDGFX/powerbar/pull/2) and [`powerbar.stream.py`](https://github.com/XDGFX/powerbar/blob/main/powerbar.stream.py#L293-L312): macOS 27 pack child `BatteryData`, `/100`, 32.4 °C.
- [js4jiang5/BatteryOptimizer_for_Mac issue #91](https://github.com/js4jiang5/BatteryOptimizer_for_Mac/issues/91) and [`battery.sh`](https://github.com/js4jiang5/BatteryOptimizer_for_Mac/blob/main/battery.sh#L928-L940): Darwin 27 layout change; `VirtualTemperature`; maintainer's macOS 27 note.
- [Hammerspoon PR #3200](https://github.com/Hammerspoon/hammerspoon/pull/3200): 2022 `hs.battery._report()` dumps for M1 Pro macOS 12.3 and Intel 2019 macOS 11.6; root temperatures and IOPS dictionaries without `Temperature`.
- [Hammerspoon2 issue #611](https://github.com/Hammerspoon/Hammerspoon2/issues/611): Mac14,5, macOS 27.2.1, no temperature in `AppleSmartBattery`/`IOPMPowerSource` top level or `BatteryData`.
- [xleon/Lastre issue #63](https://github.com/xleon/Lastre/issues/63), first comment ("Implementation plan"), findings 1–4: macOS 27 registry and IOPS observations.
- [computeaholic/small-matter issue #11](https://github.com/computeaholic/small-matter/issues/11), owner's follow-up comment (26 October 2026): Mac16,5, macOS 27.0.1, sandboxed public path, battery temperature not observed.
- [exelban/stats `Modules/Battery/readers.swift`](https://github.com/exelban/stats/blob/master/Modules/Battery/readers.swift#L231-L254): root `Temperature / 100.0`, pack fallback, SMC fallback.
- [netdata `macos_power.c`](https://github.com/netdata/netdata/blob/master/src/collectors/macos.plugin/macos_power.c#L342-L350): documented IOPS key read at lines 342–350 (assignment at line 345), chart only when exposed.
