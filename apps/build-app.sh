#!/usr/bin/env bash
set -euo pipefail

APPS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_CERT_NAME="Dotfiles Local"

usage() {
  cat <<'EOF'
Usage:
  apps/build-app.sh <Core|VPN|Files|Editor|CommandCenter> [--debug|--release] [--install] [--sign-identity <name>] [--make-cert]
  apps/build-app.sh --make-cert [--sign-identity <name>]

Options:
  --debug                 Build Debug configuration
  --release               Build Release configuration (default)
  --install               Cleanly quit any running instance by bundle ID, wait for exit,
                          and replace ${APPS_INSTALL_DIR:-/Applications}/<App>.app
  --sign-identity <name>  Code-signing identity name (or set DOTFILES_SIGN_IDENTITY)
  --make-cert             Create a local self-signed code-signing identity ("Dotfiles Local"
                          by default) in the login keychain so macOS TCC permissions
                          survive rebuilds. When passed without an app name, exits after
                          creating the certificate.
  -h, --help              Show this help message
EOF
}

identity_exists() {
  local identity="$1"
  security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${identity}\""
}

make_cert() {
  local cert_name="$1"

  if identity_exists "$cert_name"; then
    echo "==> Code-signing identity \"$cert_name\" already exists in login keychain."
    return 0
  fi

  local openssl_bin="/usr/bin/openssl"
  if [[ ! -x "$openssl_bin" ]]; then
    openssl_bin="$(command -v openssl || true)"
  fi
  if [[ -z "$openssl_bin" ]]; then
    echo "ERROR: openssl not found; cannot generate local signing certificate." >&2
    return 1
  fi

  local login_keychain
  login_keychain="$(security default-keychain -d user 2>/dev/null | tr -d ' "' || true)"
  if [[ -z "$login_keychain" || ! -f "$login_keychain" ]]; then
    login_keychain="$HOME/Library/Keychains/login.keychain-db"
  fi

  echo "==> Creating local self-signed code-signing identity: \"$cert_name\""
  echo "    Keychain: $login_keychain"
  echo "    macOS may prompt for your login password or Touch ID to trust the certificate."

  (
    local tmp_dir p12_pass
    tmp_dir="$(mktemp -d)"
    chmod 700 "$tmp_dir"
    trap 'rm -rf "$tmp_dir"' EXIT

    cat > "$tmp_dir/cert.cnf" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
prompt             = no
x509_extensions    = codesign_ext

[ req_dn ]
CN = ${cert_name}

[ codesign_ext ]
keyUsage         = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

    "$openssl_bin" req -x509 -newkey rsa:2048 -nodes \
      -keyout "$tmp_dir/key.pem" \
      -out "$tmp_dir/cert.pem" \
      -days 3650 \
      -config "$tmp_dir/cert.cnf" 2>/dev/null

    p12_pass="$("$openssl_bin" rand -hex 24)"

    local pkcs12_args=(-export -inkey "$tmp_dir/key.pem" -in "$tmp_dir/cert.pem" -out "$tmp_dir/identity.p12" -passout "pass:${p12_pass}")
    if ! "$openssl_bin" version 2>/dev/null | grep -qi "LibreSSL"; then
      pkcs12_args+=(-legacy)
    fi
    "$openssl_bin" pkcs12 "${pkcs12_args[@]}"

    security import "$tmp_dir/identity.p12" \
      -k "$login_keychain" \
      -f pkcs12 \
      -P "$p12_pass" \
      -T /usr/bin/codesign \
      -T /usr/bin/security >/dev/null

    security add-trusted-cert \
      -r trustRoot \
      -p codeSign \
      -k "$login_keychain" \
      "$tmp_dir/cert.pem"
  )

  if identity_exists "$cert_name"; then
    echo "==> Created and trusted signing identity: \"$cert_name\""
  else
    echo "WARNING: Certificate was imported, but \"$cert_name\" did not appear in 'security find-identity -v -p codesigning'." >&2
    echo "         Verify trust settings in Keychain Access (Code Signing: Always Trust)." >&2
    return 1
  fi
}

quit_running_app() {
  local bundle_id="$1"
  local app_name="$2"
  local timeout_secs=10

  command -v osascript >/dev/null 2>&1 || return 0

  local running_count
  running_count="$(osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  return $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]).count;
}
' -- "$bundle_id" 2>/dev/null || echo 0)"

  if [[ "${running_count:-0}" -eq 0 ]]; then
    return 0
  fi

  echo "==> Quitting running ${app_name} (${bundle_id})..."
  osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  var apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]);
  for (var i = 0; i < apps.count; i++) {
    apps.objectAtIndex(i).terminate;
  }
}
' -- "$bundle_id" >/dev/null 2>/dev/null || true

  local attempts=$((timeout_secs * 5))
  local i=0
  while [[ "$i" -lt "$attempts" ]]; do
    running_count="$(osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  return $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]).count;
}
' -- "$bundle_id" 2>/dev/null || echo 0)"
    if [[ "${running_count:-0}" -eq 0 ]]; then
      echo "    ${app_name} exited cleanly."
      return 0
    fi
    sleep 0.2
    i=$((i + 1))
  done

  echo "ERROR: ${app_name} (${bundle_id}) did not exit within ${timeout_secs}s." >&2
  echo "       Quit it manually and re-run with --install." >&2
  return 1
}

write_info_plist() {
  local app_name="$1"
  local bundle_id="$2"
  local plist_path="$3"

  local display_name="$app_name"
  if [[ "$app_name" == "CommandCenter" ]]; then
    display_name="Command Center"
  fi

  local extra_entries=""
  case "$app_name" in
    Core|VPN)
      extra_entries='    <key>LSUIElement</key>
    <true/>'
      ;;
    Files)
      extra_entries='    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Folder</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.folder</string>
            </array>
        </dict>
    </array>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Files needs access to browse and manage items in your Desktop folder.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Files needs access to browse and manage items in your Documents folder.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Files needs access to browse and manage items in your Downloads folder.</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>Files needs access to browse and manage external drives and removable volumes.</string>
    <key>NSNetworkVolumesUsageDescription</key>
    <string>Files needs access to browse and mount network file shares.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Files searches your local network for SMB, AFP, and SFTP file servers.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_smb._tcp</string>
        <string>_afpovertcp._tcp</string>
        <string>_sftp-ssh._tcp</string>
    </array>'
      ;;
    Editor)
      extra_entries='    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Text Document</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.text</string>
                <string>public.source-code</string>
                <string>public.plain-text</string>
                <string>public.data</string>
            </array>
        </dict>
    </array>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Editor needs access to open and save files in your Desktop folder.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Editor needs access to open and save files in your Documents folder.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Editor needs access to open and save files in your Downloads folder.</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>Editor needs access to open and save files on external drives and removable volumes.</string>
    <key>NSNetworkVolumesUsageDescription</key>
    <string>Editor needs access to open and save files on network file shares.</string>'
      ;;
  esac

  cat > "$plist_path" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${display_name}</string>
    <key>CFBundleExecutable</key>
    <string>${app_name}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${bundle_id}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${display_name}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 ${display_name}</string>
    <key>NSHighResolutionCapable</key>
    <true/>
${extra_entries}
</dict>
</plist>
EOF
}

APP_NAME=""
CONFIG="release"
INSTALL=0
MAKE_CERT=0
EXPLICIT_SIGN_ID="${DOTFILES_SIGN_IDENTITY:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    Core|VPN|Files|Editor|CommandCenter)
      if [[ -n "$APP_NAME" ]]; then
        echo "ERROR: Multiple app names specified: $APP_NAME and $1" >&2
        usage >&2
        exit 1
      fi
      APP_NAME="$1"
      ;;
    --debug)
      CONFIG="debug"
      ;;
    --release)
      CONFIG="release"
      ;;
    --install)
      INSTALL=1
      ;;
    --make-cert)
      MAKE_CERT=1
      ;;
    --sign-identity)
      if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then
        echo "ERROR: --sign-identity requires a certificate name." >&2
        exit 1
      fi
      EXPLICIT_SIGN_ID="$2"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

if [[ "$MAKE_CERT" -eq 1 ]]; then
  if [[ "$EXPLICIT_SIGN_ID" == "-" ]]; then
    echo "ERROR: --make-cert cannot be used with ad-hoc signing identity '-'." >&2
    exit 1
  fi
  cert_target="${EXPLICIT_SIGN_ID:-$DEFAULT_CERT_NAME}"
  make_cert "$cert_target"
  if [[ -z "$APP_NAME" ]]; then
    exit 0
  fi
fi

if [[ -z "$APP_NAME" ]]; then
  echo "ERROR: Specify an app to build (Core, VPN, Files, Editor, or CommandCenter) or --make-cert." >&2
  usage >&2
  exit 1
fi

PKG_DIR="$APPS_DIR/$APP_NAME"
if [[ ! -f "$PKG_DIR/Package.swift" ]]; then
  echo "ERROR: Package directory not found: $PKG_DIR" >&2
  exit 1
fi

case "$APP_NAME" in
  Core)
    BUNDLE_ID="com.dotfiles.core"
    EXTRA_PRODUCTS=(CoreHIDGuard)
    ;;
  VPN)
    BUNDLE_ID="com.dotfiles.vpn"
    EXTRA_PRODUCTS=()
    ;;
  Files)
    BUNDLE_ID="com.dotfiles.files"
    EXTRA_PRODUCTS=()
    ;;
  Editor)
    BUNDLE_ID="com.dotfiles.editor"
    EXTRA_PRODUCTS=()
    ;;
  CommandCenter)
    BUNDLE_ID="com.dotfiles.command-center"
    EXTRA_PRODUCTS=()
    ;;
esac

if [[ -n "$EXPLICIT_SIGN_ID" && "$EXPLICIT_SIGN_ID" != "-" ]]; then
  if ! identity_exists "$EXPLICIT_SIGN_ID"; then
    echo "ERROR: Requested signing identity \"$EXPLICIT_SIGN_ID\" not found in login keychain." >&2
    echo "       Run: ./apps/build-app.sh --make-cert --sign-identity \"$EXPLICIT_SIGN_ID\"" >&2
    exit 1
  fi
fi

cd "$PKG_DIR"

if [[ "${#EXTRA_PRODUCTS[@]}" -gt 0 ]]; then
  echo "==> Building ${APP_NAME} & ${EXTRA_PRODUCTS[*]} (${CONFIG})..."
else
  echo "==> Building ${APP_NAME} (${CONFIG})..."
fi

swift build -c "$CONFIG" --product "$APP_NAME"
for prod in ${EXTRA_PRODUCTS[@]+"${EXTRA_PRODUCTS[@]}"}; do
  swift build -c "$CONFIG" --product "$prod"
done

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP_DIR="$PKG_DIR/build/${APP_NAME}.app"
CONTENTS_DIR="$APP_DIR/Contents"

rm -rf "$APP_DIR"
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"
if [[ "${#EXTRA_PRODUCTS[@]}" -gt 0 ]]; then
  mkdir -p "$CONTENTS_DIR/Helpers"
fi

cp "$BIN_DIR/$APP_NAME" "$CONTENTS_DIR/MacOS/$APP_NAME"
chmod +x "$CONTENTS_DIR/MacOS/$APP_NAME"

for prod in ${EXTRA_PRODUCTS[@]+"${EXTRA_PRODUCTS[@]}"}; do
  cp "$BIN_DIR/$prod" "$CONTENTS_DIR/Helpers/$prod"
  chmod +x "$CONTENTS_DIR/Helpers/$prod"
done

for bundle in "$BIN_DIR"/*.bundle; do
  if [[ -d "$bundle" ]]; then
    cp -R "$bundle" "$CONTENTS_DIR/Resources/"
  fi
done

if [[ ! -f "$PKG_DIR/scripts/generate-icon.swift" ]]; then
  echo "ERROR: Icon generator not found: $PKG_DIR/scripts/generate-icon.swift" >&2
  exit 1
fi

echo "==> Generating ${APP_NAME} AppIcon.icns..."
swift "$PKG_DIR/scripts/generate-icon.swift" \
  "$CONTENTS_DIR/Resources/AppIcon.icns"

write_info_plist "$APP_NAME" "$BUNDLE_ID" "$CONTENTS_DIR/Info.plist"

echo "==> Code signing ${APP_NAME}.app..."
SIGN_ID="-"
CODESIGN_EXTRA_FLAGS=(--options runtime)

if [[ -n "$EXPLICIT_SIGN_ID" && "$EXPLICIT_SIGN_ID" != "-" ]]; then
  SIGN_ID="$EXPLICIT_SIGN_ID"
  CODESIGN_EXTRA_FLAGS=(--options runtime --timestamp=none)
  echo "    Using Keychain signing identity: $SIGN_ID (hardened runtime)"
elif [[ "$EXPLICIT_SIGN_ID" != "-" ]] && identity_exists "$DEFAULT_CERT_NAME"; then
  SIGN_ID="$DEFAULT_CERT_NAME"
  CODESIGN_EXTRA_FLAGS=(--options runtime --timestamp=none)
  echo "    Using Keychain signing identity: $SIGN_ID (hardened runtime)"
else
  cat >&2 <<EOF
WARNING: No local code-signing identity ("${DEFAULT_CERT_NAME}") found!
         Falling back to ad-hoc signing ("-"). Ad-hoc signatures bind TCC permissions
         (Accessibility, Screen Recording) to the binary cdhash, so macOS
         will revoke permissions on every rebuild.
         Create a stable local signing certificate once with:
           ./apps/build-app.sh --make-cert
EOF
fi

if [[ "$APP_NAME" == "Core" ]]; then
  codesign --force ${CODESIGN_EXTRA_FLAGS[@]+"${CODESIGN_EXTRA_FLAGS[@]}"} --sign "$SIGN_ID" \
    --identifier "com.dotfiles.core.hidguard" "$CONTENTS_DIR/Helpers/CoreHIDGuard"
fi

codesign --force ${CODESIGN_EXTRA_FLAGS[@]+"${CODESIGN_EXTRA_FLAGS[@]}"} --sign "$SIGN_ID" \
  --identifier "$BUNDLE_ID" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "==> Built: $APP_DIR"

if [[ "$INSTALL" -eq 1 ]]; then
  DEST_DIR="${APPS_INSTALL_DIR:-/Applications}"
  DEST_DIR="${DEST_DIR%/}"
  [[ -n "$DEST_DIR" ]] || DEST_DIR="/"

  if [[ "$DEST_DIR" == "/Applications" && "${APPS_SKIP_QUIT:-0}" != "1" ]]; then
    quit_running_app "$BUNDLE_ID" "$APP_NAME"
  fi

  mkdir -p "$DEST_DIR"
  DEST_APP="${DEST_DIR}/${APP_NAME}.app"
  STAGE_APP="${DEST_DIR}/.${APP_NAME}.app.staging.$$"
  echo "==> Installing to ${DEST_APP}..."
  rm -rf "$STAGE_APP"
  if ! ditto "$APP_DIR" "$STAGE_APP"; then
    rm -rf "$STAGE_APP"
    exit 1
  fi
  rm -rf "$DEST_APP"
  mv "$STAGE_APP" "$DEST_APP"
  echo "==> Installed: ${DEST_APP}"
fi
