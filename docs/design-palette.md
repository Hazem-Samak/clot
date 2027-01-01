# Clot design palette

The crimson gauge takes its colors from the Clot logo. The background
changes from ivory to dark burgundy. Use at most one crimson primary
button per view.

The tables give sRGB colors from the [Basic and Pro interface](../menubar/pro/pro_ui.m)
and [Preview overview](../menubar/preview/design.blood).

## Shared colors and surfaces

| Role | Light | Dark |
| --- | --- | --- |
| Clot Crimson | `#B80D28` | `#C8102E` |
| Glow Red | `#E81F33` | `#FF2E3F` |
| Deep Blood | `#6E0814` | `#6E0814` |
| Canvas | `#FAF5F2` | `#1A0D12` |
| Basic and Pro panels | `#FFFFFF` | `#24151B` |
| Preview overview card | `#FFFFFF` | `#1A0D12` |
| Track | `#F3E4E6` | `#2F1C24` |
| Border | `#D8DCE0` | `#3D2730` |
| Primary text | `#241318` | `#F5F2F0` |
| Basic and Pro secondary text | `#6B5A60` | `#9A8F94` |
| Preview secondary text | `#7A6A70` | `#9A8F94` |

The Preview bar and the Basic and Pro ring progress from Deep Blood
through Clot Crimson to Glow Red. In dark mode, Preview's
[History](../menubar/popover/history_view.blood) and
[Preferences](../menubar/popover/preferences_view.blood) cards use the track
color with a silver border (`#C7CCD1` at 18% opacity). In light mode
they use white cards and the standard border. Preview uses `#3FB96B`
for charging samples in History.

## Basic and Pro details

| Role | Light | Dark |
| --- | --- | --- |
| Alternate panel | `#FFFCFB` | `#2D1B23` |
| Hairline | `#EADEE1` | `#36222B` |
| Charging | `#167A43` | `#4CC97A` |
| Warning | `#8A5200` | `#F5A524` |
| Temperature chart | `#E09212` | `#F5A524` |
| Alert text | `#9A0A21` | `#FF6B78` |
| Information and power chart | `#1F5FA8` | `#7FB3EE` |

## Menu bar icon

macOS tints the monochrome menu bar images. Monitor uses native symbols.
Preview, Basic and Pro use a bolt for charging, a drop for discharging
or stale readings, and a battery outline for other fresh readings with
a percentage. A menu bar drop alone does not indicate a charge hold.

## Holding signal in Basic and Pro

The drop beside the gauge status and the **Held at N%** text in the
popover and History share one rule. The engine must be paused and the
battery percentage must equal the current engine limit within the slider
range. A fresh reading must show external power and a charge state of
`Charged` or `NotCharging`.

A mismatch storm, active Top Up or Discharge, or a conflicting time
estimate hides the signal. If battery power is available, the reading
must be within ±500 mW, the same noise threshold used by History.
These checks describe the observed state. They cannot identify what
stopped charging.

## Popover previews

See the synthetic [dark](popover-dark.png) and [light](popover-light.png)
renders. The original “Holding” example illustrates the design only.
