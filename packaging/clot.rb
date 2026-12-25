# typed: strict
# frozen_string_literal: true

# TEMPLATE ONLY — Clot is not published in Homebrew and this cask is not installable.
# The public source repository is https://github.com/Hazem-Samak/clot, but there
# is no GitHub release, tag or signed/notarized Clot-<version>.dmg yet, and there
# is no Homebrew tap. The URLs below point at where future release assets would
# live; they do not resolve to a release today.
#
# Before publishing (owner action; see docs/release.md, "Homebrew installation"):
#   1. Confirm the release owner/repo (currently `Hazem-Samak`/`clot`) in `url`,
#      `homepage` and `verified` once the signed release exists.
#   2. Set `version` to the released version (0.12.0 was built locally in the
#      working tree but has no release DMG yet) and update the URL if the
#      release asset is named differently.
#   3. Replace `sha256` with the 64-character SHA-256 from Clot-<version>.dmg.sha256.
#   4. Replace every <bundle-id> with the stable CFBundleIdentifier chosen for
#      the signed public build. The ad-hoc previews use local.clot.menubar.preview10
#      (Phase 10) and local.clot.menubar (standard); neither is decided for release.
#   5. Confirm `depends_on arch` / `depends_on macos` still match the release.
#   6. Put this file at Casks/clot.rb in a `homebrew-clot` tap repository (or
#      submit it to homebrew/cask once the release meets Homebrew's notability
#      and notarization requirements).
#
# The public build must be Developer ID signed, notarized and stapled before a
# cask points at it. Until then this file fails `brew audit` on purpose: the
# URL, checksum and bundle identifier are placeholders, not live values.

cask "clot" do
  version "0.12.0" # TEMPLATE: replace with the released version.
  sha256 "REPLACE_WITH_64_HEX_SHA256_FROM_DMG_CHECKSUM_FILE"

  url "https://github.com/Hazem-Samak/clot/releases/download/v#{version}/Clot-#{version}.dmg",
      verified: "github.com/Hazem-Samak/clot/"
  name "Clot"
  desc "Menu-bar battery monitor with an optional charge-limit preview"
  homepage "https://github.com/Hazem-Samak/clot"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Current builds are arm64-only and target macOS 13 (Ventura). Intel Macs and
  # older macOS versions have not been validated; see docs/release.md.
  depends_on arch: :arm64
  depends_on macos: ">= :ventura"

  app "Clot.app"

  # TEMPLATE: substitute the stable public bundle identifier before publishing.
  # Quit is best-effort; the app bundle itself is removed by the `app` stanza.
  uninstall quit: "<bundle-id>"

  # TEMPLATE: local data written by the signed public build (preferences,
  # Application Support, caches, saved state). Do not ship the placeholder.
  # The Phase 10 preview stores History at
  #   ~/Library/Application Support/local.clot.menubar.preview10/history.bin
  # and the standard build at ~/Library/Preferences/local.clot.menubar.plist;
  # include those only if the public bundle identifier matches them.
  zap trash: [
    "~/Library/Application Support/<bundle-id>",
    "~/Library/Caches/<bundle-id>",
    "~/Library/Preferences/<bundle-id>.plist",
    "~/Library/Saved Application State/<bundle-id>.savedState",
  ]

  caveats <<~EOS
    Clot is in development. Charge-limit controls are an experimental preview
    restricted to Mac16,12 on macOS 27.3 (26C62); the standard monitor is
    read-only. Clot sends no telemetry and needs no account.
    See the project documentation for supported hardware and known limitations.
  EOS
end
