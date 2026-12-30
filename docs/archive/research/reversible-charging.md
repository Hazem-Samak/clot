> **Historical record.** This document describes earlier builds and trials. Use [current charging and recovery guidance](../../charge-management.md) and [current tests](../../testing.md) for development. Links below refer to the [preserved source](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/docs/reversible-charging.md).

# Can a power assertion pause charging on Apple silicon?

**Decision, 28 December 2026:** Keep power assertions out of Clot’s
charging controls. In the Apple source reviewed here, a process can see
an active assertion even when the driver sent no command to the charger.

## What the sources establish

- **Public API.** Apple’s [assertion types](https://developer.apple.com/documentation/iokit/iopmlib_h/iopmassertiontypes)
  and the macOS 27.3 SDK (`IOKit/pwr_mgt/IOPMLib.h`, lines 275–380 and
  1000–1037) offer no documented charging pause. The SDK describes release
  at a retain count of zero (647–663). The status query reports the maximum
  assertion level across holders (713–727).
- **Private operations.** Apple’s [private header](https://github.com/apple-oss-distributions/IOKitUser/blob/23a611d9d194b63465f6df2abfdda63d71c87e97/pwr_mgt.subproj/IOPMLibPrivate.h#L532-L538) distinguishes
  inhibiting battery charging (`ChargeInhibit`) from disabling AC power
  inflow (`DisableInflow`). The header says both require root. The
  [daemon checks](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/pmconfigd/PMAssertions.c#L1127-L1134) allow root or admin for restricted
  assertions, and the [driver’s user client](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/AppleSmartBatteryManager/AppleSmartBatteryManagerUserClient.cpp#L104-L150) checks
  administrator privilege. These checks provide no supported access
  contract for Clot.
- **Why success can mislead.** The [daemon](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/pmconfigd/PMAssertions.c#L5353-L5391) updates its
  aggregate level before calling a [helper](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/pmconfigd/PMAssertions.c#L1694-L1740) that ignores the
  driver’s result. The driver’s [platform condition](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/AppleSmartBatteryManager/AppleSmartBattery.h#L32-L33) excludes
  ARM64. Both [battery operations](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/AppleSmartBatteryManager/AppleSmartBatteryManager.cpp#L360-L395) start with a success
  result. Only the non-ARM64 Mac branch sends the SMBus command and
  updates the corresponding property.
- **What release does.** The daemon [releases a process’s assertions on
  exit](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/pmconfigd/PMAssertions.c#L4650-L4701). Its [aggregate handler](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/pmconfigd/PMAssertions.c#L5353-L5391) skips
  the release command while another holder remains. Even on the
  [SMBus path](https://github.com/apple-oss-distributions/PowerManagement/blob/dc081c6cca8184bd1f49987ac70a800f2b19b0de/AppleSmartBatteryManager/SmbusHandler.cpp#L695-L713), re-enabling charging uses a fixed value,
  without restoring the previous charging policy.

The driver and daemon links pin Apple’s PowerManagement revision
`dc081c6cca8184bd1f49987ac70a800f2b19b0de`. The private header pins
IOKitUser `23a611d9d194b63465f6df2abfdda63d71c87e97`. We have not established
a match to the shipping binaries on Mac16,12 with macOS 27.3 (26C62).
This review used source and headers only. No assertion was created.

## Implication for Clot

A future control needs independent evidence of the owner, the actual
charging state, and the outcome of cancellation or expiry after sleep
or process exit. An assertion ID, its reported level and a saved limit
cannot establish those facts. The [offline simulations](https://github.com/Hazem-Samak/clot/blob/b65e386551bf492a5fdf92b61be1999d8decf79c/policy/README.md#one-controller-at-a-time)
assume explicit ownership evidence. They have no connection to macOS.
