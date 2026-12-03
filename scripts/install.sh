#!/bin/bash
# Installs the CodeDrop agent (LaunchAgent) and registers the native messaging host for
# Chromium browsers. Everything goes under your home folder; nothing needs sudo.
#
#   ./scripts/install.sh [--extension-id ID] [--no-launch]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EXTENSION_ID="$(tr -d '[:space:]' < "$ROOT/extension/EXTENSION_ID")"
LAUNCH=1
while [ $# -gt 0 ]; do
  case "$1" in
    --extension-id) EXTENSION_ID="$2"; shift 2 ;;
    --no-launch) LAUNCH=0; shift ;;
    *) echo "unknown option: $1" >&2; exit 64 ;;
  esac
done
[[ "$EXTENSION_ID" =~ ^[a-p]{32}$ ]] || { echo "invalid extension id: $EXTENSION_ID" >&2; exit 64; }

LABEL="com.codedrop.agent"
HOST_NAME="com.codedrop.host"
SUPPORT="$HOME/Library/Application Support/CodeDrop"
BIN="$SUPPORT/bin/codedrop"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOGS="$HOME/Library/Logs/CodeDrop"

echo "==> Building"
swift build -c release --package-path "$ROOT/agent" >/dev/null
BUILT="$(swift build -c release --package-path "$ROOT/agent" --show-bin-path)/codedrop"

echo "==> Installing $BIN"
mkdir -p "$SUPPORT/bin" "$LOGS" "$HOME/Library/LaunchAgents"
chmod 700 "$SUPPORT"
install -m 755 "$BUILT" "$BIN"
codesign --force --sign - --identifier "$LABEL" "$BIN" 2>/dev/null || true

echo "==> Writing LaunchAgent"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$BIN</string><string>agent</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardErrorPath</key><string>$LOGS/agent.log</string>
</dict>
</plist>
PLIST

echo "==> Registering native messaging host"
MANIFEST="{
  \"name\": \"$HOST_NAME\",
  \"description\": \"CodeDrop: verification codes from Messages\",
  \"path\": \"$BIN\",
  \"type\": \"stdio\",
  \"allowed_origins\": [\"chrome-extension://$EXTENSION_ID/\"]
}"
AS="$HOME/Library/Application Support"
registered=0
for browser in "Google/Chrome" "Google/Chrome Beta" "Google/Chrome Canary" "Chromium" \
               "BraveSoftware/Brave-Browser" "Microsoft Edge" "Arc/User Data" "Vivaldi"; do
  if [ -d "$AS/$browser" ]; then
    mkdir -p "$AS/$browser/NativeMessagingHosts"
    printf '%s\n' "$MANIFEST" > "$AS/$browser/NativeMessagingHosts/$HOST_NAME.json"
    echo "    $browser"
    registered=1
  fi
done
[ "$registered" = 1 ] || echo "    (no Chromium browser profile found; install Chrome first, then rerun)"

if [ "$LAUNCH" = 1 ]; then
  echo "==> Starting agent"
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
fi

cat <<NEXT

Almost done:
  1. Give the agent Full Disk Access so it can read Messages:
     System Settings → Privacy & Security → Full Disk Access → + → choose
       $BIN
     (In the file picker press ⌘⇧G and paste the path above.)
  2. Load the extension: open chrome://extensions, turn on Developer mode,
     click "Load unpacked" and pick
       $ROOT/extension
  3. Check:  "$BIN" status

Each reinstall changes the binary, so you may need to turn Full Disk Access off and on again.
NEXT

if [ "$LAUNCH" = 1 ]; then
  open -R "$BIN" || true
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles" || true
fi
