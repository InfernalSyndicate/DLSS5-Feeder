#!/usr/bin/env bash
# Give the DLSS 5 Feeder helper window its own taskbar entry on KDE Plasma.
#
# Under Proton every window a game opens -- the feeder helper included -- gets the game's
# WM_CLASS (steam_app_<id>), set on the Linux side where the helper cannot change it, so Plasma
# stacks the helper onto the game's taskbar button. This adds:
#   * ~/.local/share/applications/dlss5-feed-host.desktop  (hidden from menus, DLSS 5 Deploy icon)
#   * a KWin window rule that matches ONLY windows titled "DLSS 5 Feed host" and assigns them to
#     that desktop entry, which is what Plasma's task manager groups and draws icons by.
#
#   kde-feeder-taskbar.sh            install (idempotent)
#   kde-feeder-taskbar.sh --remove   undo both
set -euo pipefail

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DESKTOP="$DATA/applications/dlss5-feed-host.desktop"
RULE_ID="dlss5-feed-host-taskbar"

KW="$(command -v kwriteconfig6 || command -v kwriteconfig5 || true)"
KR="$(command -v kreadconfig6 || command -v kreadconfig5 || true)"
[ -n "$KW" ] && [ -n "$KR" ] || { echo "not KDE Plasma (no kwriteconfig): nothing to do"; exit 0; }

reload_kwin() {
    for q in qdbus6 qdbus-qt6 qdbus; do
        command -v "$q" >/dev/null 2>&1 && { "$q" org.kde.KWin /KWin reconfigure >/dev/null 2>&1 && return; }
    done
    command -v dbus-send >/dev/null 2>&1 &&
        dbus-send --session --type=method_call --dest=org.kde.KWin /KWin org.kde.KWin.reconfigure >/dev/null 2>&1 || true
}

rules="$("$KR" --file kwinrulesrc --group General --key rules 2>/dev/null || true)"
# rules is a comma-separated list; rebuild it without our id
others="$(printf '%s' "$rules" | tr ',' '\n' | grep -vx "$RULE_ID" | grep -v '^$' | paste -sd, - || true)"

if [ "${1:-}" = "--remove" ]; then
    "$KW" --file kwinrulesrc --group General --key rules "$others"
    "$KW" --file kwinrulesrc --group General --key count "$(printf '%s' "$others" | tr ',' '\n' | grep -c . || true)"
    "$KW" --file kwinrulesrc --group "$RULE_ID" --key Description --delete
    for k in title titlematch wmclass wmclassmatch wmclasscomplete types desktopfile desktopfilerule; do
        "$KW" --file kwinrulesrc --group "$RULE_ID" --key "$k" --delete
    done
    rm -f "$DESKTOP"
    reload_kwin
    echo "removed the DLSS 5 Feeder taskbar rule"
    exit 0
fi

mkdir -p "$(dirname "$DESKTOP")"
cat > "$DESKTOP" <<'EOF'
[Desktop Entry]
Type=Application
Name=DLSS 5 Feeder
Comment=DLSS 5 neural rendering helper (started by the game; not launched from here)
Icon=dlss5-deploy
Exec=true
NoDisplay=true
Terminal=false
EOF

"$KW" --file kwinrulesrc --group "$RULE_ID" --key Description     "DLSS 5 Feeder: own taskbar entry"
"$KW" --file kwinrulesrc --group "$RULE_ID" --key title           "DLSS 5 Feed host"
"$KW" --file kwinrulesrc --group "$RULE_ID" --key titlematch      2      # substring
"$KW" --file kwinrulesrc --group "$RULE_ID" --key wmclass         "steam_app_"
"$KW" --file kwinrulesrc --group "$RULE_ID" --key wmclassmatch    2      # substring
"$KW" --file kwinrulesrc --group "$RULE_ID" --key wmclasscomplete false
"$KW" --file kwinrulesrc --group "$RULE_ID" --key types           1      # normal windows
"$KW" --file kwinrulesrc --group "$RULE_ID" --key desktopfile     "dlss5-feed-host"
"$KW" --file kwinrulesrc --group "$RULE_ID" --key desktopfilerule 2      # force

newrules="$RULE_ID${others:+,$others}"
"$KW" --file kwinrulesrc --group General --key rules "$newrules"
"$KW" --file kwinrulesrc --group General --key count "$(printf '%s' "$newrules" | tr ',' '\n' | grep -c .)"

command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$(dirname "$DESKTOP")" >/dev/null 2>&1 || true
reload_kwin
echo "installed: the DLSS 5 Feeder window gets its own taskbar entry (restart the game if it is running)"
