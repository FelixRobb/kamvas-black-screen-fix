#!/bin/zsh
# Fixes a pen display (e.g. Huion Kamvas) that stays black, or shows
# "Choose to Mirror or Extend Display", after Screen Mirroring was used with
# "Window or App". macOS saves that display with IndependentOutput = true and
# keeps restoring it. This removes the flag from the saved display settings and
# restarts WindowServer before it can write the old copy back.
#
# Usage (run while logged in as the affected user, admin or not):
#   zsh fix-kamvas.command           check, then fix if needed
#   zsh fix-kamvas.command --check   only report, change nothing
#
# A standard account can run this. The account's own display settings need no
# admin rights. Reading and replacing the system-wide settings, and restarting
# WindowServer, do. If this account is not an administrator, macOS opens a
# dialog where someone types an administrator's name and password.
set -euo pipefail

SYS_DOMAIN=/Library/Preferences/com.apple.windowserver.displays
USER_DOMAIN=com.apple.windowserver.displays
WORK=$(mktemp -d /tmp/kamvas-fix.XXXXXX)
BACKUP="$HOME/kamvas-fix-backup-$(date +%Y%m%d-%H%M%S)"

count_flags() { grep -c IndependentOutput "$1" || true; }

# Removes every IndependentOutput key and the true/false value on the line after
# it, wherever it sits in the file. The file must already be XML, where plutil puts
# each key and value on its own line. Uses awk rather than python3, which on a Mac
# without the developer tools only prompts to install them.
strip_flags() {
  awk '
    /<key>IndependentOutput<\/key>/ { skip = 1; next }
    skip { skip = 0; if ($0 ~ /^[[:space:]]*<(true|false)\/>[[:space:]]*$/) next }
    { print }
  ' "$1" > "$1.tmp"
  plutil -lint -s "$1.tmp"
  mv "$1.tmp" "$1"
}

# Runs a script file as root. Administrators are asked in the terminal.
# Standard accounts get the macOS dialog, which accepts any admin account.
run_as_root() {
  local script=$1
  if id -Gn | tr ' ' '\n' | grep -qx admin; then
    sudo /bin/zsh "$script"
  else
    osascript -e "do shell script \"/bin/zsh $(printf %q "$script")\" with administrator privileges"
  fi
}

echo "== Pen display mirroring fix =="
echo "This Mac: $(scutil --get ComputerName 2>/dev/null || hostname), user: $USER, macOS $(sw_vers -productVersion)"
if id -Gn | tr ' ' '\n' | grep -qx admin; then
  echo "This account is an administrator."
else
  echo "This account is not an administrator."
  echo "When a password box appears, enter an administrator's name and password."
fi
echo

# The system file is normally readable by everyone. Fall back to root if not.
if ! defaults export "$SYS_DOMAIN" "$WORK/system.plist" 2>/dev/null; then
  cat > "$WORK/export-system.zsh" <<EOF
defaults export "$SYS_DOMAIN" "$WORK/system.plist"
chown "$USER" "$WORK/system.plist"
EOF
  run_as_root "$WORK/export-system.zsh"
fi
defaults -currentHost export "$USER_DOMAIN" "$WORK/user.plist" 2>/dev/null || true
plutil -convert xml1 "$WORK/system.plist" 2>/dev/null || true
plutil -convert xml1 "$WORK/user.plist" 2>/dev/null || true

sys_before=$( [[ -s "$WORK/system.plist" ]] && count_flags "$WORK/system.plist" || echo 0 )
user_before=$( [[ -s "$WORK/user.plist" ]] && count_flags "$WORK/user.plist" || echo 0 )
echo "Displays saved in mirroring-only mode: system=$sys_before user=$user_before"

if [[ "$sys_before" == 0 && "$user_before" == 0 ]]; then
  echo "Nothing to fix on this account. (If the display is still black, this is a different problem.)"
  exit 0
fi
if [[ "${1:-}" == "--check" ]]; then
  echo "Check only; nothing changed."
  exit 0
fi

mkdir -p "$BACKUP"
cp "$WORK"/*.plist "$BACKUP"/ 2>/dev/null || true
echo "Backup saved to $BACKUP"
echo
echo "Save your work in other apps: this will log you out."
echo ">>> Unplug the pen display now, then press Enter"
read -r _
sleep 2

# Re-export after unplugging, because unplugging makes WindowServer save again.
defaults export "$SYS_DOMAIN" "$WORK/system.plist" 2>/dev/null || true
defaults -currentHost export "$USER_DOMAIN" "$WORK/user.plist" 2>/dev/null || true
plutil -convert xml1 "$WORK/system.plist" 2>/dev/null || true
plutil -convert xml1 "$WORK/user.plist" 2>/dev/null || true

[[ -s "$WORK/system.plist" ]] && strip_flags "$WORK/system.plist"
[[ -s "$WORK/user.plist" ]] && strip_flags "$WORK/user.plist"
sys_after=$( [[ -s "$WORK/system.plist" ]] && count_flags "$WORK/system.plist" || echo 0 )
user_after=$( [[ -s "$WORK/user.plist" ]] && count_flags "$WORK/user.plist" || echo 0 )
echo "Flags left in the cleaned copies: system=$sys_after user=$user_after"
if [[ "$sys_after" != 0 || "$user_after" != 0 ]]; then
  echo "Could not remove the flag from the copies; stopping without logging out."
  exit 1
fi

# The running window server rewrites these files the moment they are saved
# through the settings cache, which is why an earlier version read the flag
# straight back and refused to log out. Copy the files into place and force-quit
# the window server in the same step, so it never gets to write the old copy.
HOST_UUID=$(ioreg -d2 -c IOPlatformExpertDevice | awk -F'"' '/IOPlatformUUID/{print $4; exit}')
USER_PLIST="$HOME/Library/Preferences/ByHost/com.apple.windowserver.displays.${HOST_UUID}.plist"
if [[ ! -e "$USER_PLIST" ]]; then
  USER_PLIST=$(ls "$HOME"/Library/Preferences/ByHost/com.apple.windowserver.displays.*.plist 2>/dev/null | head -1 || true)
fi

cat > "$WORK/apply-and-restart.zsh" <<EOF
set -euo pipefail
if [[ -s "$WORK/system.plist" ]]; then
  cp -f "$WORK/system.plist" "$SYS_DOMAIN.plist"
  chown root:admin "$SYS_DOMAIN.plist"
  chmod 644 "$SYS_DOMAIN.plist"
fi
if [[ -n "$USER_PLIST" && -s "$WORK/user.plist" ]]; then
  cp -f "$WORK/user.plist" "$USER_PLIST"
  chown "$USER" "$USER_PLIST"
  chmod 600 "$USER_PLIST"
fi
# Stop the settings cache and the window server together, before either can
# save the old copy over the files just written. The cache may already be
# stopped, so its failure must not skip the window server.
killall -9 cfprefsd || true
killall -9 WindowServer
EOF

echo "Asking for an administrator to replace the settings and log out."
run_as_root "$WORK/apply-and-restart.zsh"
