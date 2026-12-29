# Regression check for printable literals in each executable. Dynamic,
# constructed or encoded names may be invisible here. Never print input.
NF { populated = 1 }
/temporarilyOverrideMCL|temporarilyDisableMCL|disableMCL|enableMCL|AppleSMC/ { forbidden = 1 }
/ClotFixture|ClotTestCharge|ClotTestSavedOnly|ClotStatusProbe|--saved-only/ { forbidden = 1 }
/PowerUI\.framework|availableChargeLimitsWithError:|getMCLLimitWithError:|isMCLSupported|isMCLCurrentlyEnabled:/ { reader = 1 }
/PowerUISmartChargeClient/ { client = 1 }
/setMCLLimit:error:/ { setter = 1 }
/^\/usr\/bin\/pmset$/ { pmset = 1 }
/^battlimit$/ { query = 1 }
END {
    if (role != "parent" && role != "panel" && role != "registration") exit 2
    if (!populated || forbidden) exit 1
    if (role != "panel" && (reader || client || setter)) exit 1
    if (role == "registration" && (!pmset || !query)) exit 1
    if (role != "registration" && (pmset || query)) exit 1
    if (role == "panel" && (!client || !setter)) exit 1
}
