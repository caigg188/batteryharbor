#!/bin/zsh
# Builds the Swift package and assembles BatteryHarbor.app.
#   ./package-swift.sh [output-dir]        -> build.noindex/BatteryHarbor.app
#   RELEASE=1 ./package-swift.sh release   -> release/BatteryHarbor-<version>-preview.dmg
#
# With RELEASE=1 the signed app is staged in release.noindex/, packed into a UDZO
# image, verified by mounting it again, and then discarded: release/ only ever
# holds the final DMG.
set -eu
project_dir="${0:A:h}"

sdk_version=$(xcrun --sdk macosx --show-sdk-version) || {
  print -u2 'Cannot find the macOS SDK; select Xcode 26 or newer with xcode-select or DEVELOPER_DIR.'
  exit 1
}
sdk_major="${sdk_version%%.*}"
if [[ "${sdk_major}" != <-> ]] || (( sdk_major < 26 )); then
  print -u2 "The macOS 26 SDK or newer is required to build (found ${sdk_version}). The app still targets macOS 14+."
  exit 1
fi

output_dir="${1:-${project_dir}/build.noindex}"
case "${output_dir}/" in
  *.noindex/*) ;;
  *) output_dir="${output_dir}.noindex" ;;
esac
mkdir -p "${output_dir}"
bundle="${output_dir}/BatteryHarbor.app"

# Packs a signed bundle into release/BatteryHarbor-<version>-preview.dmg.
# Staging lives in release.noindex/ and is removed once the image verifies.
package_dmg() {
  local bundle="${1}"
  local version image image_tmp stage mount runtime_version
  version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${bundle}/Contents/Info.plist")
  image="${project_dir}/release/BatteryHarbor-${version}-preview.dmg"
  # hdiutil normalizes the output extension to .dmg, so the temp image keeps the
  # final file name and only differs by directory.
  # hdiutil cannot create a UDZO image on this external APFS artifacts volume
  # ("resource busy"), so the disposable image lives on the boot volume while the
  # staged app stays under release.noindex/.
  image_tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/batteryharbor-dmg.XXXXXX")
  image_tmp="${image_tmp_dir}/$(basename "${image}")"
  mkdir -p "${project_dir}/release" "${project_dir}/release.noindex"
  stage=$(mktemp -d "${project_dir}/release.noindex/dmg.XXXXXX")
  trap "rm -rf '${stage}' '${image_tmp_dir}'" EXIT

  print "→ stage BatteryHarbor ${version} for packaging"
  ditto "${bundle}" "${stage}/BatteryHarbor.app"
  codesign --verify --strict "${stage}/BatteryHarbor.app"
  ln -s /Applications "${stage}/Applications"

  # Build into a temp image first: -ov would otherwise delete the last good DMG
  # before a failing hdiutil call (for example when packaging outside a fully
  # privileged session, where hdiutil is denied).
  print "→ hdiutil create (UDZO)"
  rm -f "${image_tmp}"
  if ! hdiutil create -quiet -volname "BatteryHarbor ${version}" -srcfolder "${stage}" \
      -fs HFS+ -format UDZO "${image_tmp}"; then
    print -u2 "hdiutil create failed; DMG packaging needs full disk access (the previous image is untouched)"
    exit 1
  fi
  mv -f "${image_tmp}" "${image}"
  hdiutil verify "${image}"

  print "→ mount and re-verify the packaged app"
  mount=$(hdiutil attach -nobrowse -readonly -noautoopen "${image}" | awk -F'\t' 'END { print $NF }')
  if [[ -z "${mount}" || ! -d "${mount}/BatteryHarbor.app" ]]; then
    print -u2 "failed to mount ${image}"
    exit 1
  fi
  codesign --verify --strict "${mount}/BatteryHarbor.app"
  cmp "${bundle}/Contents/MacOS/BatteryHarbor" "${mount}/BatteryHarbor.app/Contents/MacOS/BatteryHarbor"
  runtime_version=$("${mount}/BatteryHarbor.app/Contents/MacOS/BatteryHarbor" --version)
  [[ "${runtime_version}" == "${version}" ]] || { print -u2 "bundle ${version} != runtime ${runtime_version}"; exit 1; }
  hdiutil detach "${mount}" -quiet || hdiutil detach "${mount}" -force -quiet

  rm -rf "${stage}" "${image_tmp_dir}"
  trap - EXIT
  dmg_path="${image}"
  print "Verified release: ${image}"
}

# Keep SwiftPM's default sandbox outside environments that cannot nest it.
# Set this only when the enclosing environment already restricts the build.
swift_flags=()
if [[ "${SWIFTPM_DISABLE_SANDBOX:-0}" == "1" ]]; then
  swift_flags+=(--disable-sandbox)
fi

print "→ swift build (unsigned release)"
( cd "${project_dir}" && swift build -c release --product BatteryHarbor "${swift_flags[@]}" )
binary="$( cd "${project_dir}" && swift build -c release --show-bin-path "${swift_flags[@]}" )/BatteryHarbor"

rm -rf "${bundle}"
mkdir -p "${bundle}/Contents/MacOS" "${bundle}/Contents/Resources"
cp "${binary}" "${bundle}/Contents/MacOS/BatteryHarbor"

# Keep the icon in the repository instead of depending on an installed copy.
icon_source="${project_dir}/Assets/AppIcon.icns"
[[ -f "${icon_source}" ]] && cp "${icon_source}" "${bundle}/Contents/Resources/AppIcon.icns"

# Menu bar template: a transparent glyph the system tints for either appearance.
menu_icon_source="${project_dir}/Assets/MenuBarIcon.png"
[[ -f "${menu_icon_source}" ]] && cp "${menu_icon_source}" "${bundle}/Contents/Resources/MenuBarIcon.png"

# Built-in wallpapers: four graded 2560×1707 HEICs plus their 640×400 gallery crops.
wallpapers="${project_dir}/Assets/Wallpapers"
[[ -d "${wallpapers}" ]] && cp -R "${wallpapers}" "${bundle}/Contents/Resources/Wallpapers"

# Device category glyphs (Harbor Blue), one PNG per category.
device_icons="${project_dir}/Assets/DeviceIcons"
[[ -d "${device_icons}" ]] && cp -R "${device_icons}" "${bundle}/Contents/Resources/DeviceIcons"

python3 - "${bundle}/Contents/Info.plist" <<'PY'
import plistlib, sys
p = {
    # Keep in sync with Preferences.bundleIdentifier.
    'CFBundleIdentifier': 'io.github.caigg188.batteryharbor',
    'CFBundleName': 'BatteryHarbor',
    'CFBundleDisplayName': 'BatteryHarbor',
    'CFBundleExecutable': 'BatteryHarbor',
    'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': '0.9.0',
    'CFBundleVersion': '28',
    'LSMinimumSystemVersion': '14.0',
    'LSUIElement': True,
    'CFBundleIconFile': 'AppIcon',
    'NSHighResolutionCapable': True,
    'NSBluetoothAlwaysUsageDescription': '读取已配对蓝牙键鼠的电量并显示在设备列表中。',
    'NSBluetoothPeripheralUsageDescription': '读取已配对蓝牙键鼠的电量并显示在设备列表中。',
    'NSHumanReadableCopyright': 'BatteryHarbor · local utility · swift',
}
with open(sys.argv[1], 'wb') as f:
    plistlib.dump(p, f)
PY

# TCC records Input Monitoring against the signature; a stable identity keeps the grant
# across rebuilds, so prefer the Apple Development certificate over ad-hoc.
signing_identity="${CODE_SIGN_IDENTITY:-}"
if [[ -z "${signing_identity}" ]]; then
  signing_identity=$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)
fi
[[ -n "${signing_identity}" ]] || signing_identity="-"
print "Signing with: ${signing_identity}"
codesign --force --sign "${signing_identity}" --identifier io.github.caigg188.batteryharbor "${bundle}"
codesign --verify --strict --verbose=2 "${bundle}"

if [[ "${RELEASE:-0}" == "1" ]]; then
  package_dmg "${bundle}"
  # release/ only carries the DMG; the staged app is a build intermediate.
  rm -rf "${bundle}"
  print "Install with: open '${dmg_path}'"
else
  print "Built: ${bundle}"
  print "Install with: ditto --noextattr --norsrc '${bundle}' /Applications/BatteryHarbor.app && xattr -cr /Applications/BatteryHarbor.app"
fi
