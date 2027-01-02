#!/usr/bin/env bash
#
# autowallp-kde.sh — switch wallpaper based on active virtual desktop,
# screen orientation, and light/dark color scheme, on KDE Plasma.
#
# -----------------------------------------------------------------------
# DEPENDENCIES (install before running)
# -----------------------------------------------------------------------
#   bash              - already on Fedora by default
#   kdotool           - ships in Fedora's own repos (Fedora 43+, no COPR
#                       needed). `sudo dnf install kdotool`
#   kreadconfig6      - part of kconfig (kf6), ships with Plasma 6 on
#                       Fedora 45 by default. If missing: `sudo dnf install kf6-kconfig`
#   qdbus6            - REQUIRED (not optional). plasma-apply-wallpaperimage
#                       is not used; the wallpaper is set through
#                       PlasmaShell's scripting interface. Part of qt6-qttools.
#                       `sudo dnf install qt6-qttools`
#   kscreen-doctor    - Wayland-native screen/orientation query, ships
#                       with Plasma itself (same code that backs the
#                       Display Configuration KCM) — nothing extra to
#                       install.
#   jq                - parses kscreen-doctor's JSON output.
#                       `sudo dnf install jq`
#   grep, sleep, pkill
#                     - coreutils/procps-ng, already present.
#
# -----------------------------------------------------------------------

check_deps() {
  local missing=()
  local cmd pkg
  # command -> package to suggest installing
  for cmd_pkg in "kdotool:kdotool" "kreadconfig6:kf6-kconfig" \
                 "kscreen-doctor:plasma-workspace" "jq:jq"; do
    cmd="${cmd_pkg%%:*}"
    pkg="${cmd_pkg##*:}"
    if ! command -v "$cmd" &>/dev/null; then
      missing+=("$cmd (sudo dnf install -y $pkg)")
    fi
  done

  # qdbus6 is a special case: Fedora's qt6-qttools package names the
  # binary qdbus-qt6, not qdbus6, so a plain dnf install may not be enough.
  if ! command -v qdbus6 &>/dev/null; then
    if command -v qdbus-qt6 &>/dev/null; then
      missing+=("qdbus6 (found qdbus-qt6 instead; run: sudo ln -sf \"\$(command -v qdbus-qt6)\" /usr/local/bin/qdbus6)")
    else
      missing+=("qdbus6 (sudo dnf install -y qt6-qttools, then: sudo ln -sf \"\$(command -v qdbus-qt6)\" /usr/local/bin/qdbus6)")
    fi
  fi

  if [ "${#missing[@]}" -gt 0 ]; then
    echo "autowallp-kde.sh: missing required command(s):" >&2
    for m in "${missing[@]}"; do
      echo "  - $m" >&2
    done
    exit 1
  fi
}

check_deps

get_desktop() {
  local ws
  ws="$(kdotool get_desktop 2>/dev/null)"
  # kdotool is 1-indexed; normalize to 0-indexed
  if [[ -n "$ws" && "$ws" =~ ^[0-9]+$ ]]; then
    echo $((ws - 1))
  else
    echo 0
  fi
}

get_orientation() {
  # Wayland-native replacement for xrandr. Rotation codes per KDE's own
  # KScreen::Output::Rotation enum: None=1, Left=2, Inverted=4, Right=8.
  local rot
  rot="$(kscreen-doctor -j 2>/dev/null | jq -r '.outputs[] | select(.name | test("eDP")) | .rotation' | head -n 1)"
  case "$rot" in
    2) echo "left" ;;
    4) echo "inverted" ;;
    8) echo "right" ;;
    *) echo "normal" ;;   # covers 1 (None) and any lookup failure
  esac
}

is_dark_mode() {
  kreadconfig6 --group "General" --key "ColorScheme" 2>/dev/null | grep -iq "dark"
}

set_autowallp() {
  local config_dir="${XDG_CONFIG_HOME:-"$HOME"/.config}/autowallp"

  if [[ "$orientation" == "normal" || "$orientation" == "inverted" ]]; then
    light_wall="$config_dir/wall-light$workspace_number"
    dark_wall="$config_dir/wall-dark$workspace_number"
  else
    light_wall="$config_dir/wallp-light$workspace_number"
    dark_wall="$config_dir/wallp-dark$workspace_number"
  fi

  # Fallback to index 0 if file for this workspace doesn't exist
  [[ ! -f "$light_wall" ]] && light_wall="$config_dir/wall-light0"
  [[ ! -f "$dark_wall" ]] && dark_wall="$config_dir/wall-dark0"

  local target_wall="$light_wall"
  is_dark_mode && target_wall="$dark_wall"

  # Plasma's desktops() returns one containment per screen (per activity),
  # NOT one per virtual desktop. All virtual desktops share it, so we swap
  # its wallpaper each time the active virtual desktop changes.
  local script_output
  script_output="$(qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript \
    "desktops().forEach(function (d) { d.wallpaperPlugin = 'org.kde.image'; d.currentConfigGroup = ['Wallpaper', 'org.kde.image', 'General']; d.writeConfig('Image', 'file://$target_wall'); d.reloadConfig(); }); print('AUTOWALLP_OK');" 2>&1)"

  if [[ "$script_output" != *AUTOWALLP_OK* ]]; then
    echo "autowallp-kde.sh: failed to set wallpaper: $script_output" >&2
  fi
}

workspace_number="$(get_desktop)"
orientation="$(get_orientation)"
scheme="$(is_dark_mode && echo dark || echo light)"

while [ "$workspace_number" == "-1" ]; do
  workspace_number="$(get_desktop)"
  sleep 0.2
done

set_autowallp

while true; do
  current_ws="$(get_desktop)"
  current_ori="$(get_orientation)"
  current_scheme="$(is_dark_mode && echo dark || echo light)"

  if [ "$current_ws" != "$workspace_number" ] || [ "$current_ori" != "$orientation" ] || [ "$current_scheme" != "$scheme" ]; then
    workspace_number="$current_ws"
    orientation="$current_ori"
    scheme="$current_scheme"
    set_autowallp
  fi

  sleep 0.2
done
