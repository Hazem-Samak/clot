# OpenMono

Clot bundles the unmodified upright Regular and SemiBold desktop fonts from
[Anomaly's OpenMono v1.002](https://github.com/anomalyco/openmono/tree/v1.002/fonts/OpenMono/ttf).
See [OFL.txt](OFL.txt) for the copyright notices and SIL Open Font License 1.1.

| File | SHA-256 |
| --- | --- |
| `OpenMono-Regular.ttf` | `bbda8a0991d8b6383c5c47dd4b77dbe7520bc8ccb4cf053958222bca2421be5b` |
| `OpenMono-SemiBold.ttf` | `fed7594185931abb3428365ff8e4c95636adc9bfd5140ee6a50334d6081e4fc9` |
| `OFL.txt` | `1cd7104eb5b154ededc31554380a42d73aff422da1be1e726e3317581b6b4962` |

The build copies these three files to `Contents/Resources/Fonts` before
signing. `ATSApplicationFontsPath` lets AppKit resolve the faces within the
bundle in both Clot and ClotLimit. No installation or network access is needed.
