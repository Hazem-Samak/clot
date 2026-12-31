# typed: strict
# frozen_string_literal: true

# TEMPLATE ONLY — Clot Basic is not published in Homebrew and this cask is not installable.
# The public source repository is https://github.com/Hazem-Samak/clot, but there
# is no GitHub release, tag or signed/notarized ClotBasic-<version>.dmg yet, and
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
#      ClotBasic-<version>.dmg.sha256.
#   4. Confirm the stable CFBundleIdentifier chosen for the signed public build.
#      Local builds currently use local.clot.menubar.basic; update the
#      `uninstall` and `zap` entries below if the public identifier changes.
#   5. Confirm `depends_on arch` / `depends_on macos` still match the release.
#   6. Put this file at Casks/clot-basic.rb in a `homebrew-clot` tap repository
#      (or submit it to homebrew/cask once the release meets Homebrew's
#      notability and notarization requirements).
#
# The public build must be Developer ID signed, notarized and stapled before a
# cask points at it. Until then this file fails `brew audit` on purpose: the
# URL, checksum and version are placeholders, not live release values.

cask "clot-basic" do
  version "1.0.0" # TEMPLATE: replace with the released version.
  sha256 "REPLACE_WITH_64_HEX_SHA256_FROM_DMG_CHECKSUM_FILE"

  url "https://github.com/Hazem-Samak/clot/releases/download/v#{version}/ClotBasic-#{version}.dmg",
      verified: "github.com/Hazem-Samak/clot/"
  name "Clot Basic"
  desc "Menu-bar battery manager with unprivileged charge limiting and no helper"
  homepage "https://github.com/Hazem-Samak/clot"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Current builds are arm64-only and target macOS 14.4 (Sonoma). Intel Macs and
  # older macOS versions have not been validated; see docs/release.md.
  depends_on arch: :arm64
  depends_on macos: ">= 14.4"

  app "ClotBasic.app"

  # TEMPLATE: update if the public bundle identifier differs from the local
  # build. Clot Basic installs no helper or launchd job. Quit is best-effort;
  # the app bundle itself is removed by the `app` stanza.
  uninstall quit: "local.clot.menubar.basic"

  # TEMPLATE: local settings and schedules written by the signed public build.
  # Clot Basic stores its preferences in the app's defaults domain; update the
  # identifier here if the public build uses a different one.
  zap trash: [
    "~/Library/Application Support/local.clot.menubar.basic",
    "~/Library/Caches/local.clot.menubar.basic",
    "~/Library/Preferences/local.clot.menubar.basic.plist",
    "~/Library/Saved Application State/local.clot.menubar.basic.savedState",
  ]

  caveats <<~EOS
    Clot Basic is the zero-helper edition: it installs no privileged helper,
    asks for no administrator password and uses no root or SMC access. Charge
    control uses the unprivileged PowerUI driver on macOS 26 and later for
    80–100% limits. Sailing, Top Up, 8-slot Schedules, History and Power Flow
    charts, Keep Awake, notifications and Launch at Login are included. Clot
    sends no telemetry and needs no account. Clot Basic is free software under
    GPL-3.0-only.
  EOS
end
