#!/usr/bin/env bash
set -Eeuo pipefail

readonly deployment_dir="${DEPLOYMENT_DIR:-/opt/grocery-tracker/deploy}"
readonly environment_file="${ENVIRONMENT_FILE:-/etc/grocery-tracker/.env}"
readonly lock_directory="${UPDATE_LOCK_DIRECTORY:-${TMPDIR:-/tmp}/grocery-tracker-update.lock}"

if [[ ! -r "$environment_file" ]]; then
  echo "Missing $environment_file" >&2
  exit 1
fi

# This file is administrator-controlled and contains simple KEY=VALUE entries.
set -a
# shellcheck disable=SC1090
source "$environment_file"
set +a

: "${DOCKERHUB_USERNAME:?Set DOCKERHUB_USERNAME in $environment_file}"
: "${POSTGRES_DB:?Set POSTGRES_DB in $environment_file}"
: "${POSTGRES_USER:?Set POSTGRES_USER in $environment_file}"
: "${POSTGRES_PASSWORD:?Set POSTGRES_PASSWORD in $environment_file}"
: "${CONFIG_PATH_ON_HOST:?Set CONFIG_PATH_ON_HOST in $environment_file}"
: "${CLOUDFLARE_TUNNEL_TOKEN:?Set CLOUDFLARE_TUNNEL_TOKEN in $environment_file}"

if [[ ! -r "$CONFIG_PATH_ON_HOST" ]]; then
  echo "Missing $CONFIG_PATH_ON_HOST" >&2
  exit 1
fi

acquire_lock() {
  if mkdir "$lock_directory" 2>/dev/null; then
    printf '%s\n' "$$" >"$lock_directory/pid"
    trap 'rm -f "$lock_directory/pid"; rmdir "$lock_directory"' EXIT
    return
  fi

  local existing_pid
  existing_pid="$(cat "$lock_directory/pid" 2>/dev/null || true)"
  if [[ "$existing_pid" =~ ^[0-9]+$ ]] && kill -0 "$existing_pid" 2>/dev/null; then
    echo "Another deployment update is already running."
    exit 0
  fi

  rm -f "$lock_directory/pid"
  rmdir "$lock_directory" 2>/dev/null || {
    echo "Unable to clear stale lock at $lock_directory" >&2
    exit 1
  }
  acquire_lock
}

acquire_lock

compose=(docker compose --project-directory "$deployment_dir" --env-file "$environment_file" -f "$deployment_dir/compose.yaml")
tag="${IMAGE_TAG:-latest}"

image_id() {
  docker image inspect --format '{{.Id}}' "$1" 2>/dev/null || true
}

frontend_image="$DOCKERHUB_USERNAME/grocery-tracker-frontend:$tag"
scraper_image="$DOCKERHUB_USERNAME/grocery-tracker-scraper:$tag"
migrator_image="$DOCKERHUB_USERNAME/grocery-tracker-migrator:$tag"

frontend_before="$(image_id "$frontend_image")"
scraper_before="$(image_id "$scraper_image")"
migrator_before="$(image_id "$migrator_image")"

"${compose[@]}" pull frontend scraper migrator
"${compose[@]}" up -d --wait postgres

frontend_after="$(image_id "$frontend_image")"
scraper_after="$(image_id "$scraper_image")"
migrator_after="$(image_id "$migrator_image")"

if [[ "$migrator_before" != "$migrator_after" ]]; then
  echo "Migrator image changed; applying migrations."
  "${compose[@]}" run --rm migrator
else
  echo "Migrator image unchanged; migrations not run."
fi

service_needs_start() {
  [[ -z "$("${compose[@]}" ps --status running -q "$1")" ]]
}

if [[ "$frontend_before" != "$frontend_after" ]] || service_needs_start frontend; then
  "${compose[@]}" up -d --no-deps frontend
fi
if [[ "$scraper_before" != "$scraper_after" ]] || service_needs_start scraper; then
  "${compose[@]}" up -d --no-deps scraper
fi

if service_needs_start cloudflared; then
  "${compose[@]}" up -d --no-deps cloudflared
fi
