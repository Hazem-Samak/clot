# Releasing Clot

Publish reviewed GPL-3.0-only source for Apple silicon. The supported
path is a [local build](getting-started.md). Keep ad-hoc apps and local
ZIPs private. The current plan requires no Apple membership, credentials,
auto-updater, Homebrew cask or downloadable binary.

## Source checklist

1. Match each claimed milestone to its
   [required outcome and evidence](roadmap.md#release-milestones).
   Review the diff and [compatibility claims](compatibility-security.md).
   Describe observations by revision and hardware. Separate simulations,
   supervised experiments and unresolved risks.
2. Check licensing, font provenance and synthetic artwork. Exclude private
   mockups, signing material, local builds and personal data.
3. Follow [PR verification](testing.md#release). Confirm both editions,
   the merged tree and the Site check. Document any migration requirement
   in [History](archive/history-v2.md#upgrade-and-downgrade-release-warning).

## Website

The public site is a separate [Pages deployment](../site/README.md).
Publish only with approval. A successful Site check validates source and
does not deploy it. Keep release, signing and deployment authority separate.

## Optional binary distribution

The packaging directory retains dormant prototypes. Revisit nested helper
signing, entitlements, notarization, stapling, final checksums and update
trust together before any future binary release. Never distribute an ad-hoc
build or ask users to bypass Gatekeeper.
