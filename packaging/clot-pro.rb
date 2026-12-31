# typed: strict
# frozen_string_literal: true

# TEMPLATE ONLY — Clot Pro is not published in Homebrew and this cask is not installable.
# The public source repository is https://github.com/Hazem-Samak/clot, but there
# is no GitHub release, tag or signed/notarized ClotPro-<version>.dmg yet, and
# there is no Homebrew tap. The URLs below point at where future release assets
# would live; they do not resolve to a release today.
#
# Before publishing (owner action; see docs/release.md, "Homebrew installation"):
#   1. Confirm the release owner/repo (currently `Hazem-Samak`/`clot`) in `url`,
#      `homepage` and `verified` once the signed release exists.
#   2. Set `version` to the released version (1.0.0 was built locally in the
#      working tree but has no release DMG yet) and update the URL if the
#      release asset is named differently.
#   3. Replace `sha256` with the 64-character SHA-256 from
#      ClotPro-<version>.dmg.sha256.
#   4. Confirm the stable CFBundleIdentifier chosen for the signed public build.
#      Local builds currently use local.clot.menubar.pro; update the
#      `uninstall` and `zap` entries below if the public identifier changes.
#      The bundled helper's launchd label is local.clot.pro.helper.
#   5. Confirm `depends_on arch` / `depends_on macos` still match the release.
#   6. Put this file at Casks/clot-pro.rb in a `homebrew-clot` tap repository
#      (or submit it to homebrew/cask once the release meets Homebrew's
#      notability and notarization requirements).
#
# The public build must be Developer ID signed, notarized and stapled before a
# cask points at it. Until then this file fails `brew audit` on purpose: the
# URL, checksum and version are placeholders, not live release values.

cask "clot-pro" do
  version "1.0.0" # TEMPLATE: replace with the released version.
  sha256 "REPLACE_WITH_64_HEX_SHA256_FROM_DMG_CHECKSUM_FILE"

  url "https://github.com/Hazem-Samak/clot/releases/download/v#{version}/ClotPro-#{version}.dmg",
      verified: "github.com/Hazem-Samak/clot/"
  name "Clot Pro"
  desc "Full-control menu-bar battery manager with an opt-in helper daemon"
  homepage "https://github.com/Hazem-Samak/clot"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Current builds are arm64-only and target macOS 14.4 (Sonoma). Intel Macs and
  # older macOS versions have not been validated; see docs/release.md.
  depends_on arch: :arm64
  depends_on macos: ">= 14.4"

  app "ClotPro.app"

  # TEMPLATE: update if the public bundle identifier differs from the local
  # build. Clot Pro's optional ClotProHelper LaunchDaemon (local.clot.pro.helper)
  # is registered from the app with SMAppService only when the user enables it.
  # `launchctl` alone does not reliably unregister an SMAppService daemon:
  # before activating this template, unregister it in-app (or via System
  # Settings → General → Login Items & Extensions) and verify it is removed.
  # Quit is best-effort; the app bundle itself is removed by the `app` stanza.
  uninstall quit: "local.clot.menubar.pro",
            launchctl: "local.clot.pro.helper"

  # TEMPLATE: local settings and schedules written by the signed public build.
  # Clot Pro stores its preferences in the app's defaults domain; update the
  # identifier here if the public build uses a different one. The helper keeps
  # no network or analytics data and restores saved SMC bytes before exiting.
  zap trash: [
    "~/Library/Application Support/local.clot.menubar.pro",
    "~/Library/Caches/local.clot.menubar.pro",
    "~/Library/Preferences/local.clot.menubar.pro.plist",
    "~/Library/Saved Application State/local.clot.menubar.pro.savedState",
  ]

  caveats <<~EOS
    Clot Pro is the full-control edition. It starts unprivileged and works
    without a helper; the optional ClotProHelper LaunchDaemon
    (local.clot.pro.helper) is registered only when you explicitly enable it
    from Clot Pro, and macOS may ask you to approve it in System Settings →
    General → Login Items & Extensions. The helper verifies the connecting
    peer's audit token, allows 11 SMC keys and restores saved bytes on peer
    invalidation or termination with fail-closed recovery.

    Clot Pro resolves charge intents across four backends in order:
    PowerUI → GoldenGate SMC → Tahoe SMC → Preferences. It supports 20–100%
    limits, arbitrary Sailing ranges, Top Up, active Discharge and
    Auto-Discharge, Heat Protection, Automated Calibration, 8-slot Schedules,
    MagSafe LED and sleep control. It sends no telemetry, needs no account and
    keeps all settings local. Clot Pro is free software under GPL-3.0-only.
  EOS
end
