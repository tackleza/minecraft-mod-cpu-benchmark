#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
mode="${1:-parallel}"

case "$mode" in
  parallel|series)
    ;;
  *)
    echo "Usage: ./start-docker-both.sh [parallel|series]" >&2
    echo "  parallel (default): start both Docker containers at the same time" >&2
    echo "  series: start Distance Horizon first, then Voxy" >&2
    exit 1
    ;;
esac

if [[ "${START_DRY_RUN:-0}" != "1" && "${START_DOCKER_SKIP_BUILD:-0}" != "1" ]]; then
  "${SCRIPT_DIR}/start-docker-polymc.sh" build
fi

if [[ "$mode" == "series" ]]; then
  START_DOCKER_SKIP_BUILD=1 "${SCRIPT_DIR}/start-docker-polymc.sh" "distance_horizon"
  START_DOCKER_SKIP_BUILD=1 "${SCRIPT_DIR}/start-docker-polymc.sh" "voxy"
  exit 0
fi

echo "Starting both Docker containers at the same time"
START_DOCKER_SKIP_BUILD=1 "${SCRIPT_DIR}/start-docker-polymc.sh" "distance_horizon" &
distance_pid=$!
START_DOCKER_SKIP_BUILD=1 "${SCRIPT_DIR}/start-docker-polymc.sh" "voxy" &
voxy_pid=$!

status=0
wait "$distance_pid" || status=$?
wait "$voxy_pid" || status=$?
exit "$status"
