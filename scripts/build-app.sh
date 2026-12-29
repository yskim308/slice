#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="${ROOT_DIR}/build/Slice.app"
INSTALL_DIR="/Applications/Slice.app"
INSTALL=1
if [[ "${1:-}" == "--no-install" ]]; then
    INSTALL=0
fi
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "Building Slice (release)..."
cd "${ROOT_DIR}"
swift build -c release --disable-sandbox --scratch-path .build

echo "Packaging ${APP_DIR}..."
rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${ROOT_DIR}/.build/release/Slice" "${MACOS_DIR}/Slice"
chmod +x "${MACOS_DIR}/Slice"

if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
    cp "${ROOT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Slice</string>
    <key>CFBundleDisplayName</key>
    <string>Slice</string>
    <key>CFBundleExecutable</key>
    <string>Slice</string>
    <key>CFBundleIdentifier</key>
    <string>com.slice.app</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

if [[ "${INSTALL}" -eq 1 ]]; then
    if [[ -w "/Applications" ]]; then
        echo "Installing to ${INSTALL_DIR}..."
        rm -rf "${INSTALL_DIR}"
        ditto "${APP_DIR}" "${INSTALL_DIR}"
        echo "Done! Launch with: open \"${INSTALL_DIR}\""
    else
        echo "Note: /Applications is not writable; skipped install. Bundle ready at: ${APP_DIR}"
    fi
else
    echo "Done! Launch with: open \"${APP_DIR}\""
fi
