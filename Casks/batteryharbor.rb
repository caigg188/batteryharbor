cask "batteryharbor" do
  version "0.9.6"
  auto_updates true
  sha256 "142ddfb0c0c8afff279e9e3b67543c7bbeeb1a6f95a7a44533860c086a3bccf1"

  url "https://github.com/caigg188/batteryharbor/releases/download/v#{version}/BatteryHarbor-#{version}.dmg"
  name "BatteryHarbor"
  desc "Menu bar battery levels for 2.4 GHz and Bluetooth peripherals, plus DDC display control"
  homepage "https://batteryharbor.cai2ai.com/"

  depends_on macos: :sonoma

  app "BatteryHarbor.app"

  zap trash: [
    "~/Library/Application Support/BatteryHarbor",
    "~/Library/Preferences/io.github.caigg188.batteryharbor.plist",
  ]

  caveats <<~EOS
    This build is signed with a self-signed certificate and is not notarized, so the
    first launch needs System Settings → Privacy & Security → "Open Anyway".
    To skip the check entirely (only for a build you trust):
      xattr -dr com.apple.quarantine "/Applications/BatteryHarbor.app"

    The signing identity is fixed, so upgrades keep the Input Monitoring grant.
    Coming from the earlier ad-hoc build, re-authorize once under
    General settings → Permissions → Input Monitoring.
  EOS
end
