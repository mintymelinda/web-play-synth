#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if docker compose version >/dev/null 2>&1; then
    COMPOSE=(docker compose)
elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE=(docker-compose)
else
    echo "Docker Compose is required (docker compose or docker-compose)." >&2
    exit 1
fi

UPSTREAM_FILE="$ROOT_DIR/deploy/active-upstream.conf"
active_slot="$(sed -nE 's/^[[:space:]]*set[[:space:]]+\$synth_upstream[[:space:]]+synth-(blue|green);[[:space:]]*$/\1/p' "$UPSTREAM_FILE" | head -n1)"
case "$active_slot" in
    blue) target_slot=green ;;
    green) target_slot=blue ;;
    *)
        echo "Could not determine active slot from $UPSTREAM_FILE." >&2
        exit 1
        ;;
esac

target_service="synth-$target_slot"
container_id="$("${COMPOSE[@]}" ps -q "$target_service")"
if [[ -z "$container_id" ]]; then
    echo "Cannot roll back: $target_service does not exist." >&2
    exit 1
fi

status="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container_id")"
if [[ "$status" != "healthy" && "$status" != "running" ]]; then
    echo "Cannot roll back: $target_service is not healthy (status: $status)." >&2
    docker logs --tail 80 "$container_id" >&2 || true
    exit 1
fi

old_config="$(cat "$UPSTREAM_FILE")"
tmp_config="$(mktemp "$ROOT_DIR/deploy/active-upstream.conf.XXXXXX")"
printf 'set $synth_upstream synth-%s;\n' "$target_slot" > "$tmp_config"
mv "$tmp_config" "$UPSTREAM_FILE"

restore_upstream() {
    printf '%s\n' "$old_config" > "$UPSTREAM_FILE"
    "${COMPOSE[@]}" exec -T synth-proxy nginx -t &&
        "${COMPOSE[@]}" exec -T synth-proxy nginx -s reload || true
}

if ! "${COMPOSE[@]}" exec -T synth-proxy nginx -t; then
    echo "Rollback proxy configuration is invalid; restoring the active slot." >&2
    restore_upstream
    exit 1
fi
if ! "${COMPOSE[@]}" exec -T synth-proxy nginx -s reload; then
    echo "Rollback proxy reload failed; restoring the active slot." >&2
    restore_upstream
    exit 1
fi

echo "Rollback complete: synth-$target_slot is now active."
