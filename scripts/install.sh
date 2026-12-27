#!/bin/sh
# Builds the app, installs it in Applications, and starts it now and at each login.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
check_ours
scripts/build.sh
stop_running
rm -rf "$APP"
mv build/UsageWidget.app "$APP"  # Moved, not copied: links must have only one app to open.

mkdir -p "$(dirname "$AGENT")"
cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.usagewidget</string>
<key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-g</string><string>$APP</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
PLIST
plutil -lint -s "$AGENT"
open -g "$APP"
echo "Installed. Right-click the desktop, choose Edit Widgets, and search for AI Usage."
