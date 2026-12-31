#!/usr/bin/env bash
# Build an unsigned arm64 iphoneos .app and wrap it as an AltStore-compatible .ipa
# (Payload/<App>.app). No Apple ID / certificates required.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIGURATION="${CONFIGURATION:-Release}"
SCHEME="${SCHEME:-OpenVision}"
PROJECT="${PROJECT:-OpenVision.xcodeproj}"
DERIVED_DATA="${DERIVED_DATA:-$ROOT/DerivedData}"
SPM_DIR="${SPM_DIR:-$ROOT/.spm}"
OUT_DIR="${OUT_DIR:-$ROOT/dist}"
IPA_NAME="${IPA_NAME:-OpenVision-unsigned-arm64.ipa}"

mkdir -p "$OUT_DIR" "$DERIVED_DATA" "$SPM_DIR"

if [[ ! -f Config.xcconfig ]]; then
  echo "error: Config.xcconfig missing (copy Config.xcconfig.ci or Config.xcconfig.example)"
  exit 1
fi
if [[ ! -f OpenVision/Config/Config.swift ]]; then
  echo "error: OpenVision/Config/Config.swift missing"
  exit 1
fi

echo "==> Toolchain"
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
uname -m

if ! xcrun --find metal >/dev/null 2>&1; then
  echo "==> Downloading Metal Toolchain component"
  xcodebuild -downloadComponent MetalToolchain
fi

XCB=(
  xcodebuild build
  -project "$PROJECT"
  -scheme "$SCHEME"
  -configuration "$CONFIGURATION"
  -destination 'generic/platform=iOS'
  -clonedSourcePackagesDirPath "$SPM_DIR"
  -derivedDataPath "$DERIVED_DATA"
  -skipPackagePluginValidation
  -skipMacroValidation
  CODE_SIGNING_ALLOWED=NO
  CODE_SIGNING_REQUIRED=NO
  CODE_SIGN_IDENTITY=
  DEVELOPMENT_TEAM=
  ONLY_ACTIVE_ARCH=NO
)

echo "==> Building unsigned ${SCHEME} (${CONFIGURATION}) for generic/platform=iOS"
if command -v xcbeautify >/dev/null 2>&1; then
  set -o pipefail
  "${XCB[@]}" | xcbeautify --renderer github-actions
else
  "${XCB[@]}"
fi

APP_PATH="$(find "$DERIVED_DATA/Build/Products" -type d -name 'OpenVision.app' | head -n 1 || true)"
if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  echo "error: OpenVision.app not found under $DERIVED_DATA/Build/Products"
  find "$DERIVED_DATA/Build/Products" -maxdepth 3 -type d -print || true
  exit 1
fi

echo "==> Found app: $APP_PATH"
file "$APP_PATH/OpenVision" || true
lipo -info "$APP_PATH/OpenVision" 2>/dev/null || true

STAGE="$(mktemp -d)"
cleanup() { rm -rf "$STAGE"; }
trap cleanup EXIT

mkdir -p "$STAGE/Payload"
cp -R "$APP_PATH" "$STAGE/Payload/"

EXT="$STAGE/Payload/OpenVision.app/PlugIns/EdithLive.appex"
test -f "$EXT/EdithLive" || { echo "Missing EdithLive extension"; exit 1; }
HOST_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_PATH/Info.plist")
EXT_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$EXT/Info.plist")
[[ "$EXT_ID" == "$HOST_ID.edithlive" ]] || { echo "Unexpected extension bundle: $EXT_ID"; exit 1; }
chmod u+w "$EXT/EdithLive"

# Finder/zip converts non-writable SDK binaries into DOS read-only entries.
# Only touch the staged copy: iLoader must be able to sign both frameworks.
for name in MWDATCamera MWDATCore MWDATMotion MWDATInputs MWDATSpeech; do
  binary="$STAGE/Payload/OpenVision.app/Frameworks/$name.framework/$name"
  test -f "$binary" && test ! -L "$binary" || { echo "Missing binary: $name"; exit 1; }
  chmod u+w "$binary"
done
IPA_PATH="$OUT_DIR/$IPA_NAME"
rm -f "$IPA_PATH"
# AltStore requires Payload/<App>.app at the zip root. Prefer zip(1): ditto -c -k on a
# directory named Payload can emit OpenVision.app/ without the Payload/ wrapper.
(
  cd "$STAGE"
  zip -qry "$IPA_PATH" Payload
)

echo "==> IPA written: $IPA_PATH"
ls -lh "$IPA_PATH"
if command -v shasum >/dev/null; then
  shasum -a 256 "$IPA_PATH" | tee "$IPA_PATH.sha256"
elif command -v sha256sum >/dev/null; then
  sha256sum "$IPA_PATH" | tee "$IPA_PATH.sha256"
fi

python3 - <<PY
import zipfile, sys
ipa = "$IPA_PATH"
with zipfile.ZipFile(ipa) as z:
    names = z.namelist()
    for name in ("MWDATCamera", "MWDATCore", "MWDATMotion", "MWDATInputs", "MWDATSpeech"):
        entry = z.getinfo(f"Payload/OpenVision.app/Frameworks/{name}.framework/{name}")
        if entry.external_attr & 1 or not ((entry.external_attr >> 16) & 0o200):
            sys.exit(f"Read-only binary: {name}")
has_app = any(n.startswith("Payload/OpenVision.app/") for n in names)
print(f"ipa_entries={len(names)} has_OpenVision_app={has_app}")
if not has_app:
    print("ERROR: IPA missing Payload/OpenVision.app/")
    print("\n".join(names[:40]))
    sys.exit(1)
print("IPA structure OK for AltStore Classic")
PY

echo "DONE"
