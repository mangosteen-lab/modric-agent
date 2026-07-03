#!/usr/bin/env bash
#
# Modric Agent — Docker container installer (Linux).
#
#   curl -fsSL https://raw.githubusercontent.com/mangosteen-lab/modric-agent/master/scripts/install-container.sh | sudo bash
#
# Runs the agent as a container from the published image, mounting its config and
# logs under /opt/mangosteen/modric-agent-<container_name> so they persist on the
# host across image upgrades. Prompts for the connection settings; upgrade later by
# re-running with a newer image tag (containers upgrade by rolling the image, not the
# in-app "Upgrade agent" button).
#
# Non-interactive: pre-set the env vars below and no prompts are shown, e.g.
#   MODRIC_AGENT_CONTAINER_NAME=aba-1 MODRIC_TOIL_WSS_URL=wss://toil/ws/soil \
#   MODRIC_TOIL_API_KEY=key MODRIC_AGENT_LABELS="template=LINUX_ABA" \
#   sudo -E bash install-container.sh
#
# Env overrides:
#   MODRIC_AGENT_IMAGE           image ref   (default: ghcr.io/mangosteen-lab/modric-agent:latest)
#   MODRIC_AGENT_DATA_ROOT       host data root (default: /opt/mangosteen)
#   MODRIC_AGENT_CONTAINER_NAME  container name
#   MODRIC_TOIL_WSS_URL, MODRIC_TOIL_API_KEY, MODRIC_AGENT_NAME, MODRIC_AGENT_LABELS,
#   MODRIC_AGENT_CAPACITY, MODRIC_AGENT_AUTO_UPGRADE, MODRIC_AGENT_UPGRADE_CHANNEL
set -euo pipefail

IMAGE="${MODRIC_AGENT_IMAGE:-ghcr.io/mangosteen-lab/modric-agent:latest}"
DATA_ROOT="${MODRIC_AGENT_DATA_ROOT:-/opt/mangosteen}"

log()  { printf '\033[1;34m>>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

# --- preconditions ---------------------------------------------------------
command -v docker >/dev/null || die "Docker is required (install Docker first)."
docker info >/dev/null 2>&1 || die "Cannot talk to Docker — is the daemon running and do you have permission (try sudo)?"

# Prompt helper: reads from the terminal even when piped via curl|bash; skips when
# the env var is already set. Falls back to the default (or dies for a required field)
# when there's no usable terminal. Usage: ask VAR "Prompt" "default"
ask() {
  local var="$1" prompt="$2" default="${3:-}" input
  if [ -n "${!var:-}" ]; then return 0; fi
  # Try to actually open the controlling terminal (it may exist as a node yet be
  # unopenable in a no-tty context like CI); fall back to default/die if we can't.
  if ! { exec 3</dev/tty; } 2>/dev/null; then
    [ -n "$default" ] || die "Missing required input for $var (no terminal to prompt)."
    printf -v "$var" '%s' "$default"; return 0
  fi
  if [ -n "$default" ]; then
    read -r -p "$prompt [$default]: " input <&3 || true
    printf -v "$var" '%s' "${input:-$default}"
  else
    while [ -z "${input:-}" ]; do read -r -p "$prompt: " input <&3 || true; done
    printf -v "$var" '%s' "$input"
  fi
  exec 3<&-
}

# --- 1. gather inputs ------------------------------------------------------
ask MODRIC_AGENT_CONTAINER_NAME "Container name" "modric-agent"
# Sanitize to a valid docker/dir name.
CONTAINER_NAME="$(printf '%s' "$MODRIC_AGENT_CONTAINER_NAME" | tr -c 'A-Za-z0-9_.-' '-')"
[ -n "$CONTAINER_NAME" ] || die "Invalid container name."

ask MODRIC_TOIL_WSS_URL        "Toil WebSocket URL (wss://host/ws/soil)"
ask MODRIC_TOIL_API_KEY        "Toil API key"
ask MODRIC_AGENT_NAME          "Machine name (registered in Toil)" "$CONTAINER_NAME"
ask MODRIC_AGENT_LABELS        "Labels (comma-separated key=value)" ""
ask MODRIC_AGENT_CAPACITY      "Max concurrent jobs" "1"
# Containers upgrade by rolling the image, so auto-upgrade defaults off.
ask MODRIC_AGENT_AUTO_UPGRADE  "Auto-upgrade (true/false)" "false"
ask MODRIC_AGENT_UPGRADE_CHANNEL "Upgrade channel" "stable"

# --- 2. host data dir (persisted conf + logs) ------------------------------
DIR="$DATA_ROOT/modric-agent-$CONTAINER_NAME"
log "Data dir: $DIR (conf + logs are bind-mounted here)"
mkdir -p "$DIR/conf" "$DIR/logs"

# --- 3. pull the image (tolerate a local-only image / offline) --------------
log "Pulling $IMAGE"
if ! docker pull "$IMAGE" 2>/dev/null; then
  docker image inspect "$IMAGE" >/dev/null 2>&1 \
    && warn "Could not pull $IMAGE; using the local copy." \
    || die "Could not pull $IMAGE and no local copy is present."
fi

# --- 4. (re)create the container -------------------------------------------
if docker inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
  warn "Replacing existing container '$CONTAINER_NAME'"
  docker rm -f "$CONTAINER_NAME" >/dev/null
fi

log "Starting container '$CONTAINER_NAME'"
docker run -d --name "$CONTAINER_NAME" --restart unless-stopped \
  -e MODRIC_TOIL_WSS_URL="$MODRIC_TOIL_WSS_URL" \
  -e MODRIC_TOIL_API_KEY="$MODRIC_TOIL_API_KEY" \
  -e MODRIC_AGENT_NAME="$MODRIC_AGENT_NAME" \
  -e MODRIC_AGENT_LABELS="$MODRIC_AGENT_LABELS" \
  -e MODRIC_AGENT_CAPACITY="$MODRIC_AGENT_CAPACITY" \
  -e MODRIC_AGENT_AUTO_UPGRADE="$MODRIC_AGENT_AUTO_UPGRADE" \
  -e MODRIC_AGENT_UPGRADE_CHANNEL="$MODRIC_AGENT_UPGRADE_CHANNEL" \
  -v "$DIR/conf:/app/conf" \
  -v "$DIR/logs:/app/logs" \
  "$IMAGE" >/dev/null

log "Done. Machine '$MODRIC_AGENT_NAME' should appear in Toil shortly."
log "Logs:    docker logs -f $CONTAINER_NAME   (and $DIR/logs/agent.log)"
log "Config:  $DIR/conf/config.ini"
log "Upgrade: re-run this with a newer MODRIC_AGENT_IMAGE tag (rolls the container)."
