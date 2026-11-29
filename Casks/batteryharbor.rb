cask "batteryharbor" do
  version "0.9.0-preview"
  sha256 "620ccba7e0a104301e4436b5737de2b304fbfe0cea84309addbc11a4809cf599"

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
    This build is ad-hoc signed and not notarized, so the first launch needs
      System Settings → Privacy & Security → "Open Anyway".
    To skip the check entirely (only for a build you trust):
      xattr -dr com.apple.quarantine "/Applications/BatteryHarbor.app"

    The signature changes with every build and the Input Monitoring grant is tied
    to it. If 2.4 GHz readings stop working after an upgrade, open
    General settings → Permissions → Input Monitoring and press
    "Reset and re-authorize…" once.
  EOS
end
