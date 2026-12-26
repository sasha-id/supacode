#!/usr/bin/env bash
# Builds the Release app and turns a copy of it into the isolated bench app:
# its own bundle id, and no supacode:// claim. Never touches /Applications.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "${root}"
out="${root}/.build/bench"
archive="${out}/supacode.xcarchive"
built="${archive}/Products/Applications/supacode.app"
bench="${out}/SupacodeBench.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
mkdir -p "${out}"

export SUPACODE_ZIG_HAS_TBD_FIX=1
DEVELOPER_DIR="$(./scripts/select-developer-dir.sh)"
export DEVELOPER_DIR

# Low priority: this Mac is also someone's workplace.
lock() { lockf /tmp/supacode-build.lock nice -n 10 taskpolicy -c utility "$@"; }

lock make "${root}/.build/.tuist-generated-stamps/development-release"
# `archive`, not `build`: xcodebuild registers a `build` product with
# LaunchServices, which would add another claimant for supacode:// links.
if ! lock xcodebuild -workspace supacode.xcworkspace -scheme supacode \
  -configuration Release -destination "platform=macOS,arch=arm64" \
  -derivedDataPath .build/DerivedData -archivePath "${archive}" archive \
  ONLY_ACTIVE_ARCH=YES ARCHS=arm64 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
  -skipMacroValidation >"${out}/build.log" 2>&1; then
  grep -E "error:|FAILED" "${out}/build.log" | head -20 >&2
  echo "Release build failed, see ${out}/build.log" >&2
  exit 1
fi

rm -rf "${bench}"
cp -Rc "${built}" "${bench}"
plist="${bench}/Contents/Info.plist"
plutil -remove CFBundleURLTypes "${plist}"
plutil -replace CFBundleIdentifier -string app.supabit.supacode.bench "${plist}"
plutil -replace CFBundleName -string SupacodeBench "${plist}"
plutil -replace CFBundleDisplayName -string SupacodeBench "${plist}"
codesign --force --sign - --options runtime \
  --entitlements supacode/supacodeDebug.entitlements "${bench}"
codesign --verify --strict "${bench}"

# Ghostty gets the same treatment, so a run cannot touch its real settings.
ghostty="${out}/GhosttyBench.app"
rm -rf "${ghostty}"
cp -Rc /Applications/Ghostty.app "${ghostty}"
plist="${ghostty}/Contents/Info.plist"
plutil -remove CFBundleDocumentTypes "${plist}"
plutil -replace CFBundleIdentifier -string com.mitchellh.ghostty.bench "${plist}"
plutil -replace CFBundleName -string GhosttyBench "${plist}"
plutil -replace CFBundleDisplayName -string GhosttyBench "${plist}"
codesign --force --deep --sign - --options runtime \
  --entitlements supacode/supacodeDebug.entitlements "${ghostty}"

clang -Wall -Wextra -O2 scripts/bench/pane.c -o "${out}/pane"

# A real identity, not ad hoc: macOS ties the granted permissions to it, so they
# survive a rebuild of the helper.
helper="${out}/SupacodeBenchHelper.app"
mkdir -p "${helper}/Contents/MacOS"
cp scripts/bench/helper-Info.plist "${helper}/Contents/Info.plist"
swiftc -parse-as-library -swift-version 6 -O -target arm64-apple-macos26.0 \
  scripts/bench/helper.swift -o "${helper}/Contents/MacOS/helper"
codesign --force --sign "${SUPACODE_BENCH_IDENTITY:-Apple Development}" "${helper}"

# Spotlight can still register an app bundle it stumbles over.
while IFS= read -r path; do
  "${lsregister}" -u "${path}" || true
done < <("${lsregister}" -dump | sed -n 's/^path: *\(.*\.app\) (0x.*/\1/p' | grep -F "${root}/.build/" || true)
handler="$(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.URLForApplicationToOpenURL($.NSURL.URLWithString("supacode://x")).path.js')"
if [ "${handler}" != /Applications/supacode.app ]; then
  echo "supacode:// links now open ${handler}; stopping" >&2
  exit 1
fi
echo "built ${bench}"
