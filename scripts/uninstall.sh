#!/bin/sh
# Removes the app, its login item and its saved readings, after asking.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
check_ours
echo "This removes:"
for item in "$APP" "$AGENT" "$DATA"; do [ -e "$item" ] && echo "  $item"; done
echo "  the saved OpenAI admin key and budget, if any"
printf "Continue? [y/N] "
read -r answer
[ "$answer" = y ] || { echo "Nothing was removed."; exit 0; }
stop_running
rm -rf "$APP" "$DATA"
rm -f "$AGENT"
security delete-generic-password -s local.usagewidget -a openai-admin >/dev/null 2>&1 || true
defaults delete local.usagewidget >/dev/null 2>&1 || true
echo "Removed. If the widget is still on your desktop, right-click it and choose Remove Widget."
