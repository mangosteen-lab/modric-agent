#!/usr/bin/env bash
#
# Uninstall a modric-agent container: stop + remove the container, then (with
# confirmation) delete its data directory (the bind-mounted conf + logs).
#
#   scripts/uninstall-container.sh [container-name]
#   curl -fsSL https://raw.githubusercontent.com/mangosteen-lab/modric-agent/master/scripts/uninstall-container.sh | sudo bash -s -- <container-name>
#
# Env overrides:
#   MODRIC_AGENT_CONTAINER_NAME   container to remove (else arg, else prompt)
#   MODRIC_AGENT_DATA_ROOT        fallback data root if the container is already gone
#   PURGE=yes|no                  delete the data dir without prompting / keep it
set -euo pipefail

log()  { printf '\033[1;34m>>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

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

command -v docker >/dev/null || die "Docker is required."
docker info >/dev/null 2>&1 || die "Cannot talk to Docker — is the daemon running and do you have permission (try sudo)?"

# --- container name: arg > env > prompt ------------------------------------
NAME="${1:-${MODRIC_AGENT_CONTAINER_NAME:-}}"
if [ -z "$NAME" ]; then
  if { exec 3</dev/tty; } 2>/dev/null; then
    while [ -z "$NAME" ]; do read -r -p "Container name to uninstall: " NAME <&3 || true; done
    exec 3<&-
  else
    die "No container name given (pass it as an argument or MODRIC_AGENT_CONTAINER_NAME)."
  fi
fi

# --- resolve the data dir from the container's conf mount (while it exists) --
if docker inspect "$NAME" >/dev/null 2>&1; then
  CONF_SRC="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/app/conf"}}{{.Source}}{{end}}{{end}}' "$NAME")"
  [ -n "$CONF_SRC" ] && DIR="$(dirname "$CONF_SRC")"
  log "Stopping and removing container '$NAME'"
  docker rm -f "$NAME" >/dev/null
else
  warn "No container named '$NAME' (already removed?)."
fi
DIR="${DIR:-${MODRIC_AGENT_DATA_ROOT:-/opt/mangosteen}/modric-agent-$NAME}"

# --- optionally delete the data dir ----------------------------------------
if [ -d "$DIR" ]; then
  if confirm_delete "Delete the data directory $DIR (config + logs)?"; then
    rm -rf "$DIR"
    log "Deleted $DIR"
  else
    log "Kept $DIR (config + logs preserved)."
  fi
else
  warn "Data directory $DIR not found."
fi

log "Container '$NAME' uninstalled. (The image is left in place; 'docker rmi' it if unused.)"
