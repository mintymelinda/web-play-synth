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

wait_for_healthy() {
    local service="$1"
    local container_id status attempt
    container_id="$("${COMPOSE[@]}" ps -q "$service")"
    if [[ -z "$container_id" ]]; then
        echo "No container found for $service." >&2
        return 1
    fi

    for attempt in $(seq 1 60); do
        status="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container_id")"
        case "$status" in
            healthy|running) return 0 ;;
            unhealthy|exited|dead)
                echo "$service failed its health check (status: $status)." >&2
                docker logs --tail 80 "$container_id" >&2 || true
                return 1
                ;;
        esac
        sleep 2
    done

    echo "Timed out waiting for $service to become healthy." >&2
    docker logs --tail 80 "$container_id" >&2 || true
    return 1
}

target_service="synth-$target_slot"

# During the one-time migration, preserve the old single-container image as
# the blue slot before replacing its public-port binding with the proxy.
legacy_ids="$(docker ps -aq --filter label=com.docker.compose.service=web-play-synth)"
legacy_image_id=""
if [[ -n "$legacy_ids" ]]; then
    legacy_container_id="$(printf '%s\n' "$legacy_ids" | head -n1)"
    legacy_image_id="$(docker inspect --format '{{.Image}}' "$legacy_container_id")"
    docker tag "$legacy_image_id" web-play-synth:previous
fi

echo "Building the new synth image for the inactive $target_slot slot."
docker build --target runtime --tag web-play-synth:local .

if [[ -n "$legacy_image_id" ]]; then
    echo "Preserving the previous single-container image in synth-blue."
    SYNTH_IMAGE=web-play-synth:previous "${COMPOSE[@]}" up -d --no-deps synth-blue
    wait_for_healthy synth-blue
fi

echo "Starting $target_service."
"${COMPOSE[@]}" up -d --no-deps "$target_service"

wait_for_healthy "$target_service"

# Remove the former single-container service on the first migration. It owns
# the public port, so it must be stopped before the new proxy can bind it.
if [[ -n "$legacy_ids" ]]; then
    echo "Removing the previous single-container deployment."
    # shellcheck disable=SC2086
    docker stop $legacy_ids >/dev/null
    # shellcheck disable=SC2086
    docker rm $legacy_ids >/dev/null
fi

old_config="$(cat "$UPSTREAM_FILE")"
tmp_config="$(mktemp "$ROOT_DIR/deploy/active-upstream.conf.XXXXXX")"
printf 'set $synth_upstream synth-%s;\n' "$target_slot" > "$tmp_config"
mv "$tmp_config" "$UPSTREAM_FILE"

proxy_id="$("${COMPOSE[@]}" ps -q synth-proxy)"
proxy_running=false
if [[ -n "$proxy_id" ]] && [[ "$(docker inspect --format '{{.State.Running}}' "$proxy_id")" == "true" ]]; then
    proxy_running=true
fi

restore_upstream() {
    printf '%s\n' "$old_config" > "$UPSTREAM_FILE"
    if [[ "$proxy_running" == "true" ]]; then
        "${COMPOSE[@]}" exec -T synth-proxy nginx -t &&
            "${COMPOSE[@]}" exec -T synth-proxy nginx -s reload || true
    fi
}

if [[ "$proxy_running" == "true" ]]; then
    if ! "${COMPOSE[@]}" exec -T synth-proxy nginx -t; then
        echo "New proxy configuration is invalid; restoring the previous upstream." >&2
        restore_upstream
        exit 1
    fi
    if ! "${COMPOSE[@]}" exec -T synth-proxy nginx -s reload; then
        echo "Proxy reload failed; restoring the previous upstream." >&2
        restore_upstream
        exit 1
    fi
else
    if ! "${COMPOSE[@]}" up -d --no-deps synth-proxy; then
        echo "Could not start the proxy; restoring the previous upstream." >&2
        printf '%s\n' "$old_config" > "$UPSTREAM_FILE"
        exit 1
    fi
    wait_for_healthy synth-proxy || {
        printf '%s\n' "$old_config" > "$UPSTREAM_FILE"
        "${COMPOSE[@]}" restart synth-proxy || true
        exit 1
    }
fi

echo "Deployment complete: synth-$target_slot is now active."
echo "The previous slot remains running for rollback."
