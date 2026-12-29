#!/usr/bin/env bash
# Deploys the latest commit of origin/main. Run by capymuzi-deploy.timer.
#
# - Waits while someone is listening, because a restart drops the queue.
# - A failed build leaves the running bot untouched and is retried after an hour.
# - A new version that does not become healthy is rolled back and not retried.
set -euo pipefail

CONTAINER=capymuzi
IMAGE=capymuzi:local
PREVIOUS_IMAGE=capymuzi:previous
STATE="${STATE_DIRECTORY:-/var/lib/capymuzi-deploy}"

is_playing() {
  # Exits 0 only when the bot reports active players. An unreachable or broken
  # bot counts as idle, so that a fix can still be deployed.
  docker exec "$CONTAINER" node -e '
    fetch("http://127.0.0.1:3000/health", { signal: AbortSignal.timeout(5000) })
      .then((response) => response.json())
      .then((health) => process.exit(health.activePlayers > 0 ? 0 : 1))
      .catch(() => process.exit(1));
  ' >/dev/null 2>&1
}

main() {
  cd "$(dirname "${BASH_SOURCE[0]}")/.."

  git fetch --quiet origin main
  local target running_image can_roll_back=false
  target="$(git rev-parse FETCH_HEAD)"

  if [[ "$(cat "$STATE/deployed" 2>/dev/null)" == "$target" ]]; then return 0; fi
  if [[ "$(cat "$STATE/rolled-back" 2>/dev/null)" == "$target" ]]; then return 0; fi
  if [[ "$(cat "$STATE/build-failed" 2>/dev/null)" == "$target" &&
        -n "$(find "$STATE/build-failed" -mmin -60)" ]]; then return 0; fi

  if is_playing; then
    echo "Music is playing, postponing ${target:0:7}."
    return 0
  fi

  echo "Deploying ${target:0:7}..."
  git merge --quiet --ff-only "$target"

  # Docker deletes an image once a build takes over its only tag, so tag the
  # running one first. Ask the container, as the tag may already be a newer build.
  running_image="$(docker inspect --format '{{.Image}}' "$CONTAINER" 2>/dev/null || true)"
  if [[ -n "$running_image" ]] && docker tag "$running_image" "$PREVIOUS_IMAGE"; then
    can_roll_back=true
  fi

  if ! docker compose build --quiet; then
    echo "$target" > "$STATE/build-failed"
    echo "Build of ${target:0:7} failed. The current version keeps running." >&2
    return 1
  fi

  if is_playing; then
    echo "Music started during the build, postponing ${target:0:7}."
    return 0
  fi

  if docker compose up --detach --no-build --wait --wait-timeout 180; then
    echo "$target" > "$STATE/deployed"
    rm -f "$STATE/build-failed" "$STATE/rolled-back"
    echo "Deployed ${target:0:7}."
    return 0
  fi

  echo "$target" > "$STATE/rolled-back"
  echo "${target:0:7} did not become healthy. Its last log lines:" >&2
  docker logs --tail 30 "$CONTAINER" >&2 || true
  if [[ "$can_roll_back" == true ]]; then
    docker tag "$PREVIOUS_IMAGE" "$IMAGE"
    docker compose up --detach --no-build --wait --wait-timeout 180
    echo "Rolled back to the previous version." >&2
  fi
  return 1
}

# Bash reads scripts as it runs them, and the merge above can replace this file.
main "$@"; exit
