#!/usr/bin/env bash
# Tablet-mode virtual keyboard switcher for KDE Plasma 6 Wayland.
# Lives in ~/.config/zsh/bin/ per user request. Self-installs its systemd user unit.
set -uo pipefail

NORMAL_IM="/usr/share/applications/fcitx5-wayland-launcher.desktop"
TABLET_IM="/usr/local/share/applications/fyi.fortime.Fcitx5Osk.KwinLauncher.desktop"

SERVICE_NAME="tablet-osk-switch.service"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT_FILE="$UNIT_DIR/$SERVICE_NAME"

# ---------- self-install mode ----------
if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$UNIT_DIR"
    cat >"$UNIT_FILE" <<EOF
[Unit]
Description=Toggle Fcitx5 OSK on tablet mode
After=graphical-session.target
PartOf=graphical-session.target

[Service]
Type=simple
ExecStart=$HOME/.config/zsh/bin/tablet-osk-switch.sh
Restart=always
RestartSec=2

[Install]
WantedBy=graphical-session.target
EOF
    systemctl --user daemon-reload
    systemctl --user enable --now "$SERVICE_NAME"
    echo "Installed and started $SERVICE_NAME"
    systemctl --user --no-pager status "$SERVICE_NAME"
    exit 0
fi

# ---------- runtime helpers ----------

# Detect which property the running KWin exposes.
vkbd_iface=""
vkbd_prop=""

detect_vkbd() {
    local introspect
    introspect="$(busctl --user introspect org.kde.KWin /VirtualKeyboard 2>/dev/null || true)"
    if grep -q 'mode' <<<"$introspect" && grep -qi 'org.kde.kwin.VirtualKeyboard' <<<"$introspect"; then
        vkbd_iface="org.kde.kwin.VirtualKeyboard"
        vkbd_prop="mode"
    elif grep -q 'enabled' <<<"$introspect"; then
        vkbd_iface="org.kde.kwin.VirtualKeyboard"
        vkbd_prop="enabled"
    else
        echo "ERROR: could not find a usable VirtualKeyboard property on /VirtualKeyboard" >&2
        echo "Run: busctl --user introspect org.kde.KWin /VirtualKeyboard" >&2
        exit 1
    fi
}

set_vkbd() {
    local on="$1"
    if [[ "$vkbd_prop" == "mode" ]]; then
        local val=0
        [[ "$on" == "true" ]] && val=1
        busctl --user set-property org.kde.KWin /VirtualKeyboard \
            "$vkbd_iface" mode u "$val" 2>/dev/null || true
    else
        busctl --user set-property org.kde.KWin /VirtualKeyboard \
            "$vkbd_iface" enabled b "$on" 2>/dev/null || true
    fi
}

apply_mode() {
    local tablet="$1"
    if [[ "$tablet" == "true" ]]; then
        kwriteconfig6 --notify --file kwinrc --group Wayland --key InputMethod "$TABLET_IM" \
            || busctl --user call org.kde.KWin /KWin org.kde.KWin reconfigure 2>/dev/null || true
        set_vkbd true
    else
        kwriteconfig6 --notify --file kwinrc --group Wayland --key InputMethod "$NORMAL_IM" \
            || busctl --user call org.kde.KWin /KWin org.kde.KWin reconfigure 2>/dev/null || true
        set_vkbd false
    fi
}

# ---------- main ----------
detect_vkbd

# Sync once at startup.
cur_tablet="$(busctl --user get-property org.kde.KWin /org/kde/KWin \
    org.kde.KWin.TabletModeManager tabletMode 2>/dev/null | awk '{print $2}' || true)"
if [[ "$cur_tablet" == "true" ]]; then
    apply_mode true
else
    apply_mode false
fi

# Follow the tablet-mode signal.
busctl --user monitor --json=short --match \
  "type='signal',interface='org.kde.KWin.TabletModeManager',member='tabletModeChanged'" |
while IFS= read -r line; do
    mode="$(jq -r '.payload.data[0]' <<<"$line" 2>/dev/null || true)"
    [[ -z "$mode" || "$mode" == "null" ]] && continue
    apply_mode "$mode"
done
