#!/usr/bin/env bash
#
# Uninstall the modric-agent (Linux / macOS): stop + remove the OS service, then
# (with confirmation) delete its directory.
#
#   curl -fsSL https://raw.githubusercontent.com/mangosteen-lab/modric-agent/master/scripts/uninstall.sh | sudo bash
#   sudo bash uninstall.sh
#
# Env overrides:
#   MODRIC_AGENT_HOME   install dir (default: /opt/mangosteen/modric-agent)
#   PURGE=yes|no        delete the directory without prompting (yes) / keep it (no)
set -euo pipefail

HOME_DIR="${MODRIC_AGENT_HOME:-/opt/mangosteen/modric-agent}"
SERVICE_NAME="modric-agent"

log()  { printf '\033[1;34m>>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

# Returns 0 (delete) / 1 (keep). PURGE=yes/no skips the prompt; default is keep.
confirm_delete() {
  local prompt="$1" ans=""
  case "${PURGE:-}" in
    [yY]|[yY][eE][sS]|1|true)  return 0 ;;
    [nN]|[nN][oO]|0|false)     return 1 ;;
  esac
  if [ -e /dev/tty ]; then
    read -r -p "$prompt [y/N]: " ans </dev/tty || true
  fi
  case "$ans" in [yY]|[yY][eE][sS]) return 0 ;; *) return 1 ;; esac
}

[ "$(id -u)" -eq 0 ] || die "Please run as root (e.g. 'sudo bash')."

# --- 1. stop + remove the OS service ---------------------------------------
if command -v systemctl >/dev/null 2>&1; then
  log "Removing systemd service '$SERVICE_NAME'"
  systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/${SERVICE_NAME}.service"
  systemctl daemon-reload >/dev/null 2>&1 || true
elif command -v launchctl >/dev/null 2>&1; then
  log "Removing launchd service (via the agent)"
  ( cd "$HOME_DIR" 2>/dev/null && uv run python -m app.main service uninstall ) \
    || warn "Could not remove the launchd service automatically — remove its plist manually."
else
  warn "No systemctl/launchctl found — skipping service removal."
fi

# --- 2. optionally delete the install directory ----------------------------
if [ -d "$HOME_DIR" ]; then
  if confirm_delete "Delete the agent directory $HOME_DIR (config, venv, logs)?"; then
    rm -rf "$HOME_DIR"
    log "Deleted $HOME_DIR"
  else
    log "Kept $HOME_DIR (config + logs preserved)."
  fi
else
  warn "Agent directory $HOME_DIR not found."
fi

log "modric-agent uninstalled."
