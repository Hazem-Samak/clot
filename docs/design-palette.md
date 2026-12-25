# Clot design palette

Palette derived from the original logo
(glass battery, crimson fill, held blood drop, thick dark-chrome frame).
Rule across modes: the crimson family never changes hue, only depth;
backgrounds flip burgundy-black <-> ivory; the chrome frame flips
gunmetal <-> light silver. Dark and light should feel like the same
app at night and day.

## Dark mode

| Name | Hex | Use |
| --- | --- | --- |
| Clot Crimson | `#C8102E` | Primary, liquid fill, buttons, active states |
| Glow Red | `#FF2E3F` | The drop, holding/clotted indicator, alerts (use sparingly) |
| Deep Blood | `#6E0814` | Liquid gradient bottom, pressed states |
| Burgundy Black | `#1A0D12` | App and dropdown background (warm black) |
| Gunmetal | `#2A2D31` | Panels, tracks, secondary buttons, borders |
| Chrome Silver | `#C7CCD1` | Highlights, hairline borders, icons on dark |
| Bone White | `#F5F2F0` | Main text |
| Ash Mauve | `#9A8F94` | Secondary text, labels |

Fill bar gradient: Deep Blood -> Clot Crimson -> Glow Red at the
surface line, like the logo.

## Light mode

| Name | Hex | Use |
| --- | --- | --- |
| Clot Crimson | `#B80D28` | Primary (deepened for contrast on white) |
| Glow Red | `#E81F33` | The drop, active states |
| Ivory Blush | `#FAF5F2` | App background |
| Panel White | `#FFFFFF` | Cards, dropdown |
| Pale Plasma | `#F3E4E6` | Tracks, tints, hover states |
| Light Chrome | `#D8DCE0` | Borders, frame |
| Burgundy Ink | `#241318` | Main text |
| Ash Mauve | `#7A6A70` | Secondary text, labels |

## Menu bar icon

Prefer a monochrome template glyph (battery outline + drop silhouette,
black with alpha) so macOS tints it for light/dark menu bars. States:

- Drop visible: holding at the charge limit.
- Drop gone, bolt shown: charging.
- Hollow outline: discharging / no current reading.

If a colored glyph is used instead, the signature is a Glow Red drop
on transparent.

## Dropdown

- Dark: Burgundy Black glass, Gunmetal tracks, crimson gradient fill
  bar, Bone White numbers, Ash Mauve labels.
- Light: Panel White on Ivory Blush, Pale Plasma tracks, same crimson
  gradient fill bar, Burgundy Ink numbers, Ash Mauve labels.
- One crimson (primary) button maximum per view.

## Semantic extras

Muted so they do not fight the red:

| Meaning | Hex |
| --- | --- |
| Heat warning | `#F5A524` |
| Healthy / charge complete | `#3FB96B` |

## Popover previews

Synthetic native renders: [dark](popover-dark.png) · [light](popover-light.png).
The original dropdown references remain local. Their “Holding” example is a
design concept; Clot displays only observed power state and verified settings.
