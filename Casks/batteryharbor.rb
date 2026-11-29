cask "batteryharbor" do
  version "0.9.0-preview"
  sha256 "7dbf65291558afb77ead8f15b039acb5f3d26a5f312a7ccf746d7fa34d18eba9"

  url "https://github.com/caigg188/batteryharbor/releases/download/v#{version}/BatteryHarbor-#{version}.dmg"
  name "BatteryHarbor"
  desc "Menu bar battery levels for 2.4 GHz and Bluetooth peripherals, plus DDC display control"
  homepage "https://github.com/caigg188/batteryharbor"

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
