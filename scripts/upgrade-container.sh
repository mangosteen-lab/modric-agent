#!/usr/bin/env bash
#
# Upgrade a modric-agent container to a newer image, preserving everything else:
# its name, restart policy, bind mounts (conf + logs), and the user config env vars.
# Containers upgrade by rolling the image — this recreates the container on the new
# image rather than using the in-app "Upgrade agent".
#
#   scripts/upgrade-container.sh [container-name]
#   curl -fsSL https://raw.githubusercontent.com/mangosteen-lab/modric-agent/master/scripts/upgrade-container.sh | sudo bash -s -- <container-name>
#
# Env overrides:
#   MODRIC_AGENT_CONTAINER_NAME   container to upgrade (else arg, else prompt)
#   MODRIC_AGENT_IMAGE            full new image ref (default: <current-repo>:<TAG>)
#   TAG                          tag to move to      (default: latest)
set -euo pipefail

log()  { printf '\033[1;34m>>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

# Only these (user-provided) env vars are carried over; image-baked ones like
# MODRIC_AGENT_COMMIT / MODRIC_IN_CONTAINER / MODRIC_AGENT_CONFIG must come from the
# NEW image so the upgraded container reports the new version/commit correctly.
KEEP_ENV="MODRIC_TOIL_WSS_URL MODRIC_TOIL_API_KEY MODRIC_AGENT_NAME MODRIC_AGENT_LABELS \
MODRIC_AGENT_CAPACITY MODRIC_AGENT_AUTO_UPGRADE MODRIC_AGENT_UPGRADE_CHANNEL"

command -v docker >/dev/null || die "Docker is required."
docker info >/dev/null 2>&1 || die "Cannot talk to Docker — is the daemon running and do you have permission (try sudo)?"

# --- container name: arg > env > prompt ------------------------------------
NAME="${1:-${MODRIC_AGENT_CONTAINER_NAME:-}}"
if [ -z "$NAME" ]; then
  if { exec 3</dev/tty; } 2>/dev/null; then
    while [ -z "$NAME" ]; do read -r -p "Container name to upgrade: " NAME <&3 || true; done
    exec 3<&-
  else
    die "No container name given (pass it as an argument or MODRIC_AGENT_CONTAINER_NAME)."
  fi
fi
docker inspect "$NAME" >/dev/null 2>&1 || die "No container named '$NAME'."

# --- read the existing container's config ----------------------------------
CUR_IMAGE="$(docker inspect -f '{{.Config.Image}}' "$NAME")"
REPO="${CUR_IMAGE%:*}"
NEW_IMAGE="${MODRIC_AGENT_IMAGE:-${REPO}:${TAG:-latest}}"

POLICY="$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$NAME")"
[ -n "$POLICY" ] && [ "$POLICY" != "no" ] || POLICY="unless-stopped"

# Bind mounts (host:container) — re-attach the same conf/logs volumes.
MOUNT_ARGS=()
while IFS= read -r m; do
  [ -n "$m" ] && MOUNT_ARGS+=(-v "$m")
done < <(docker inspect -f '{{range .Mounts}}{{if eq .Type "bind"}}{{.Source}}:{{.Destination}}{{"\n"}}{{end}}{{end}}' "$NAME")

# Carry over only the whitelisted user config env vars.
ENV_ARGS=()
while IFS= read -r kv; do
  key="${kv%%=*}"
  case " $KEEP_ENV " in *" $key "*) ENV_ARGS+=(-e "$kv") ;; esac
done < <(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$NAME")

log "Upgrading '$NAME':  $CUR_IMAGE  ->  $NEW_IMAGE"
log "Preserving: restart=$POLICY, $(( ${#MOUNT_ARGS[@]} / 2 )) mount(s), $(( ${#ENV_ARGS[@]} / 2 )) config env var(s)"

# --- pull first (so a bad/unreachable image doesn't destroy the container) --
if ! docker pull "$NEW_IMAGE" 2>/dev/null; then
  docker image inspect "$NEW_IMAGE" >/dev/null 2>&1 \
    && warn "Could not pull $NEW_IMAGE; using the local copy." \
    || die "Could not pull $NEW_IMAGE and no local copy is present."
fi

# --- recreate with rollback on failure -------------------------------------
BACKUP="${NAME}__prev_$(date +%s)"
docker rename "$NAME" "$BACKUP"
docker stop "$BACKUP" >/dev/null 2>&1 || true

if docker run -d --name "$NAME" --restart "$POLICY" \
     ${ENV_ARGS[@]+"${ENV_ARGS[@]}"} ${MOUNT_ARGS[@]+"${MOUNT_ARGS[@]}"} \
     "$NEW_IMAGE" >/dev/null; then
  docker rm -f "$BACKUP" >/dev/null 2>&1 || true
  log "Done. '$NAME' is now running $NEW_IMAGE (config + mounts preserved)."
  log "Logs: docker logs -f $NAME"
else
  warn "New container failed to start — rolling back to the previous one."
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker rename "$BACKUP" "$NAME"
  docker start "$NAME" >/dev/null
  die "Rolled back; '$NAME' is running the previous image ($CUR_IMAGE)."
fi
