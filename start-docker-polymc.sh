#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CONFIG_FILE="${SCRIPT_DIR}/start-config.json"
DOCKERFILE="${SCRIPT_DIR}/Dockerfile.polymc"
IMAGE_NAME="${POLYMC_DOCKER_IMAGE:-polymc-benchmark:latest}"

usage() {
  cat <<'USAGE'
Usage:
  ./start-docker-polymc.sh <distance_horizon|voxy>
  ./start-docker-polymc.sh build

Edit start-config.json to choose each instance's CPU core and RAM.

Optional env:
  POLYMC_DOCKER_IMAGE       Override Docker image tag
  POLYMC_HOME               Override PolyMC data directory
  START_DRY_RUN             Set to 1 to print the docker command
  START_DOCKER_HOSTNAME     Override stable container hostname
  START_DOCKER_DETACH       Set to 1 to run the container detached
  START_DOCKER_REPLACE      Set to 1 to remove an existing same-name container
  START_DOCKER_SKIP_BUILD   Set to 1 to skip image build
  START_DOCKER_SKIP_CONFIG  Set to 1 to skip PolyMC config pre-seeding
USAGE
}

if [[ "${1:-}" == "build" ]]; then
  docker build \
    --build-arg "HOST_UID=$(id -u)" \
    --build-arg "HOST_GID=$(id -g)" \
    --build-arg "HOST_USER=$(id -un)" \
    --build-arg "HOST_HOME=${HOME}" \
    -t "$IMAGE_NAME" \
    -f "$DOCKERFILE" \
    "$SCRIPT_DIR"
  exit 0
fi

instance_key="${1:-}"
if [[ -z "$instance_key" ]]; then
  usage
  exit 1
fi

if [[ ! -f "$CONFIG_FILE" ]]; then
  echo "Missing config: $CONFIG_FILE" >&2
  exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "docker is required." >&2
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 is required to read ${CONFIG_FILE}" >&2
  exit 1
fi

config_output=$(
  python3 - "$CONFIG_FILE" "$instance_key" <<'PY'
import json
import sys

config_file, instance_key = sys.argv[1], sys.argv[2]

try:
  with open(config_file, "r", encoding="utf-8") as f:
    config = json.load(f)
except json.JSONDecodeError as exc:
  print(f"Invalid JSON in {config_file}: {exc}", file=sys.stderr)
  sys.exit(1)

settings = config.get("settings", {})
instances = config.get("instances", {})

if instance_key not in instances:
  available = ", ".join(sorted(instances)) or "(none)"
  print(f"Unknown instance '{instance_key}'. Available: {available}", file=sys.stderr)
  sys.exit(1)

instance = instances[instance_key]
ram_gb = settings.get("ram_gb", 4)
min_ram_mb = settings.get("min_ram_mb", 512)
java_path = str(settings.get("java_path", "/usr/lib/jvm/java-25-openjdk/bin/java")).strip()

if not isinstance(instance, dict):
  print(f"Config error: instances.{instance_key} must be an object.", file=sys.stderr)
  sys.exit(1)

display_name = str(instance.get("name", instance_key.replace("_", " ").title())).strip()
profile_id = str(instance.get("profile", "")).strip()
window_title = str(instance.get("window_title", profile_id)).strip()
cpu_cores = instance.get("cpu_cores")

if not profile_id:
  print(f"Config error: instances.{instance_key}.profile cannot be empty.", file=sys.stderr)
  sys.exit(1)
if not isinstance(ram_gb, int) or isinstance(ram_gb, bool) or ram_gb < 1:
  print("Config error: settings.ram_gb must be a positive whole number.", file=sys.stderr)
  sys.exit(1)
if not isinstance(min_ram_mb, int) or isinstance(min_ram_mb, bool) or min_ram_mb < 1:
  print("Config error: settings.min_ram_mb must be a positive whole number.", file=sys.stderr)
  sys.exit(1)
if min_ram_mb > ram_gb * 1024:
  print("Config error: settings.min_ram_mb cannot be larger than settings.ram_gb.", file=sys.stderr)
  sys.exit(1)
if not java_path:
  print("Config error: settings.java_path cannot be empty.", file=sys.stderr)
  sys.exit(1)
if not window_title:
  print(f"Config error: instances.{instance_key}.window_title cannot be empty.", file=sys.stderr)
  sys.exit(1)
if len(window_title) > 63:
  print(f"Config error: instances.{instance_key}.window_title must be 63 characters or less.", file=sys.stderr)
  sys.exit(1)
if window_title[0] == "-" or window_title[-1] == "-" or any(not (ch.isalnum() or ch == "-") for ch in window_title):
  print(f"Config error: instances.{instance_key}.window_title must use only letters, numbers, and hyphens, and cannot start or end with a hyphen.", file=sys.stderr)
  sys.exit(1)
if not isinstance(cpu_cores, list) or not cpu_cores:
  print(f"Config error: instances.{instance_key}.cpu_cores must be a list like [0].", file=sys.stderr)
  sys.exit(1)
if any(not isinstance(core, int) or isinstance(core, bool) or core < 0 for core in cpu_cores):
  print(f"Config error: instances.{instance_key}.cpu_cores must contain CPU core numbers.", file=sys.stderr)
  sys.exit(1)
if len(set(cpu_cores)) != len(cpu_cores):
  print(f"Config error: instances.{instance_key}.cpu_cores contains duplicate cores.", file=sys.stderr)
  sys.exit(1)

print(profile_id)
print(display_name)
print(",".join(str(core) for core in cpu_cores))
print(len(cpu_cores))
print(ram_gb)
print(min_ram_mb)
print(java_path)
print(window_title)
PY
)

readarray -t cfg <<<"$config_output"
profile_id=${cfg[0]}
display_name=${cfg[1]}
cpu_list=${cfg[2]}
cpu_count=${cfg[3]}
ram_gb=${cfg[4]}
min_ram_mb=${cfg[5]}
java_path=${cfg[6]}
window_title=${cfg[7]}

poly_home="${POLYMC_HOME:-${HOME}/.local/share/PolyMC}"
container_name="polymc-benchmark-${instance_key//_/-}"
container_hostname="${START_DOCKER_HOSTNAME:-$window_title}"
runtime_config_file="/tmp/${container_name}.polymc.cfg"

require_file() {
  local file="$1"
  local description="$2"
  if [[ ! -f "$file" ]]; then
    echo "Missing ${description}: ${file}" >&2
    exit 1
  fi
}

require_dir() {
  local dir="$1"
  local description="$2"
  if [[ ! -d "$dir" ]]; then
    echo "Missing ${description}: ${dir}" >&2
    exit 1
  fi
}

require_file /usr/bin/polymc "host PolyMC binary"
require_file /usr/share/jars/JavaCheck.jar "PolyMC JavaCheck.jar"
require_file /usr/share/jars/NewLaunch.jar "PolyMC NewLaunch.jar"
require_dir "$poly_home" "PolyMC data directory"

sync_polymc_config() {
  local config_file="${poly_home}/polymc.cfg"
  local instance_file="${poly_home}/instances/${profile_id}/instance.cfg"
  local max_ram_mb=$((ram_gb * 1024))

  if [[ ! -d "${poly_home}/instances/${profile_id}" ]]; then
    echo "Missing PolyMC instance directory: ${poly_home}/instances/${profile_id}" >&2
    exit 1
  fi

  python3 - \
    "$config_file" \
    "$instance_file" \
    "$java_path" \
    "$min_ram_mb" \
    "$max_ram_mb" \
    "$container_hostname" \
    "$runtime_config_file" <<'PY'
import fcntl
import os
import sys

config_file, instance_file, java_path, min_ram_mb, max_ram_mb, hostname, runtime_config_file = sys.argv[1:]

def read_lines(path):
  lines = []
  if os.path.exists(path):
    with open(path, "r", encoding="utf-8") as f:
      lines = f.read().splitlines()
  return lines

def apply_updates(lines, updates):
  seen = set()
  output = []
  for line in lines:
    if "=" in line and not line.lstrip().startswith("#"):
      key = line.split("=", 1)[0]
      if key in updates:
        output.append(f"{key}={updates[key]}")
        seen.add(key)
        continue
    output.append(line)

  for key, value in updates.items():
    if key not in seen:
      output.append(f"{key}={value}")
  return output

def write_lines(path, lines):
  os.makedirs(os.path.dirname(path), exist_ok=True)
  tmp = f"{path}.tmp"
  with open(tmp, "w", encoding="utf-8") as f:
    f.write("\n".join(lines))
    f.write("\n")
  os.replace(tmp, path)

def upsert(path, updates):
  write_lines(path, apply_updates(read_lines(path), updates))

lock_file = f"{config_file}.docker-lock"
with open(lock_file, "w", encoding="utf-8") as lock:
  fcntl.flock(lock, fcntl.LOCK_EX)
  common = {
    "JavaPath": java_path,
    "JavaArchitecture": "64",
    "JavaRealArchitecture": "amd64",
    "MinMemAlloc": min_ram_mb,
    "MaxMemAlloc": max_ram_mb,
  }
  upsert(config_file, {
    **common,
    "IgnoreJavaWizard": "true",
  })
  runtime_lines = apply_updates(read_lines(config_file), {
    **common,
    "IgnoreJavaWizard": "true",
    "LastHostname": hostname,
  })
  write_lines(runtime_config_file, runtime_lines)
  upsert(instance_file, {
    **common,
    "OverrideJavaLocation": "true",
    "OverrideMemory": "true",
  })
PY
}

if [[ "${START_DRY_RUN:-0}" != "1" && "${START_DOCKER_SKIP_BUILD:-0}" != "1" ]]; then
  "$SCRIPT_DIR/start-docker-polymc.sh" build
fi

if [[ "${START_DRY_RUN:-0}" != "1" && "${START_DOCKER_SKIP_CONFIG:-0}" != "1" ]]; then
  sync_polymc_config
fi

if docker container inspect "$container_name" >/dev/null 2>&1; then
  if [[ "${START_DOCKER_REPLACE:-0}" == "1" ]]; then
    docker rm -f "$container_name" >/dev/null
  else
    echo "Container already exists: ${container_name}" >&2
    echo "Set START_DOCKER_REPLACE=1 to remove it before launching." >&2
    exit 1
  fi
fi

if [[ -z "${DISPLAY:-}" ]]; then
  echo "DISPLAY is not set; cannot start a GUI container." >&2
  exit 1
fi

if [[ ! -d /tmp/.X11-unix ]]; then
  echo "Missing X11 socket directory: /tmp/.X11-unix" >&2
  exit 1
fi

xauth_file=""
cleanup_xauth() {
  if [[ -n "$xauth_file" && -f "$xauth_file" && "${START_DOCKER_DETACH:-0}" != "1" ]]; then
    rm -f "$xauth_file"
  fi
}
trap cleanup_xauth EXIT

make_xauthority() {
  local file
  file=$(mktemp "/tmp/${container_name}.xauth.XXXXXX")
  chmod 600 "$file"

  if command -v xauth >/dev/null 2>&1; then
    if ! xauth nlist "$DISPLAY" 2>/dev/null | sed -e 's/^..../ffff/' | xauth -f "$file" nmerge - >/dev/null 2>&1; then
      rm -f "$file"
      echo "Failed to create Docker Xauthority file." >&2
      exit 1
    fi
  else
    rm -f "$file"
    echo "xauth is required for Docker GUI access." >&2
    exit 1
  fi

  if ! xauth -f "$file" list >/dev/null 2>&1; then
    rm -f "$file"
    echo "Docker Xauthority file is empty." >&2
    exit 1
  fi

  echo "$file"
}

xauth_file=$(make_xauthority)

docker_args=(
  run
  --rm
  --name "$container_name"
  --hostname "$container_hostname"
  --cpuset-cpus "$cpu_list"
  --memory "${ram_gb}g"
  --memory-swap "${ram_gb}g"
  --env "DISPLAY=${DISPLAY}"
  --env "XAUTHORITY=/tmp/.docker.xauth"
  --env "XDG_RUNTIME_DIR=/tmp/runtime-$(id -u)-${instance_key}"
  --env "QT_X11_NO_MITSHM=1"
  --env "JAVA_TOOL_OPTIONS=-Xms${min_ram_mb}M -Xmx${ram_gb}G -XX:ActiveProcessorCount=${cpu_count}"
  --volume "/tmp/.X11-unix:/tmp/.X11-unix:rw"
  --volume "${xauth_file}:/tmp/.docker.xauth:ro"
  --volume "/usr/bin/polymc:/usr/bin/polymc:ro"
  --volume "/usr/share/jars/JavaCheck.jar:/usr/share/jars/JavaCheck.jar:ro"
  --volume "/usr/share/jars/NewLaunch.jar:/usr/share/jars/NewLaunch.jar:ro"
  --volume "${poly_home}:${HOME}/.local/share/PolyMC:rw"
  --volume "${runtime_config_file}:${HOME}/.local/share/PolyMC/polymc.cfg:rw"
  --workdir "$HOME"
)

if [[ -f /usr/share/icons/hicolor/scalable/apps/org.polymc.PolyMC.svg ]]; then
  docker_args+=(--volume "/usr/share/icons/hicolor/scalable/apps/org.polymc.PolyMC.svg:/usr/share/icons/hicolor/scalable/apps/org.polymc.PolyMC.svg:ro")
fi

if [[ -f /usr/lib/libquazip1-qt6.so.1.5.0 ]]; then
  docker_args+=(--volume "/usr/lib/libquazip1-qt6.so.1.5.0:/usr/lib/libquazip1-qt6.so.1.5.0:ro")
fi

if [[ -d /dev/dri ]]; then
  docker_args+=(--device /dev/dri)

  seen_groups=","
  for dev in /dev/dri/renderD* /dev/dri/card*; do
    [[ -e "$dev" ]] || continue
    gid=$(stat -c '%g' "$dev")
    if [[ "$seen_groups" != *",$gid,"* ]]; then
      docker_args+=(--group-add "$gid")
      seen_groups+="$gid,"
    fi
  done
fi

host_runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
host_pulse="${host_runtime}/pulse/native"
if [[ -S "$host_pulse" ]]; then
  docker_args+=(
    --env "PULSE_SERVER=unix:/tmp/pulse/native"
    --volume "${host_pulse}:/tmp/pulse/native"
  )
fi

if [[ "${START_DOCKER_DETACH:-0}" == "1" ]]; then
  docker_args+=(--detach)
else
  docker_args+=(--interactive)
fi

container_runtime="/tmp/runtime-$(id -u)-${instance_key}"
container_cmd=(
  bash
  -lc
  "mkdir -p '${container_runtime}' && chmod 700 '${container_runtime}' && exec polymc --launch '${profile_id}'"
)

echo "Starting ${display_name} in Docker"
echo "Profile: ${profile_id}"
echo "Container: ${container_name}"
echo "Docker hostname: ${container_hostname}"
echo "Window title tag: ${window_title}"
echo "CPU limit: ${cpu_count} core(s)"
echo "RAM limit: ${min_ram_mb} MB min, ${ram_gb} GB max"
echo "Pinned cores: ${cpu_list}"
echo "Java path: ${java_path}"

if [[ "${START_DRY_RUN:-0}" == "1" ]]; then
  echo "PolyMC config sync: ${poly_home}/polymc.cfg, ${runtime_config_file}, and ${poly_home}/instances/${profile_id}/instance.cfg"
  printf 'Command: docker'
  printf ' %q' "${docker_args[@]}" "$IMAGE_NAME" "${container_cmd[@]}"
  printf '\n'
  exit 0
fi

docker "${docker_args[@]}" "$IMAGE_NAME" "${container_cmd[@]}"

if [[ "${START_DOCKER_DETACH:-0}" == "1" ]]; then
  echo "Detached container started: ${container_name}"
  echo "Temporary Xauthority file kept for this run: ${xauth_file}"
fi
