#!/bin/bash
# Removes everything install.sh added.
set -uo pipefail
LABEL="com.codedrop.agent"
AS="$HOME/Library/Application Support"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
for browser in "Google/Chrome" "Google/Chrome Beta" "Google/Chrome Canary" "Chromium" \
               "BraveSoftware/Brave-Browser" "Microsoft Edge" "Arc/User Data" "Vivaldi"; do
  rm -f "$AS/$browser/NativeMessagingHosts/com.codedrop.host.json"
done
rm -rf "$AS/CodeDrop" "$HOME/Library/Logs/CodeDrop"
echo "CodeDrop removed. Remove the extension from chrome://extensions and the codedrop entry"
echo "from System Settings → Privacy & Security → Full Disk Access."
