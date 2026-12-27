# Shared by install.sh and uninstall.sh.
APP=/Applications/UsageWidget.app
AGENT="$HOME/Library/LaunchAgents/local.usagewidget.plist"
DATA="$HOME/Library/Application Support/UsageWidget"

# Stops if something else is using the app's name.
check_ours() {
  [ -e "$APP" ] || return 0
  id=$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist" 2>/dev/null || true)
  [ "$id" = local.usagewidget ] || { echo "$APP belongs to a different app. Nothing was changed."; exit 1; }
}

# Ends the app and its widget process. macOS otherwise keeps running the old widget after an update.
stop_running() {
  pkill -f "^$APP/Contents/MacOS/UsageWidget" || true
  pkill -f "^$APP/Contents/PlugIns/UsageWidgetExtension.appex/" || true
  sleep 1
}
