# PolyMC Docker Benchmark

![PolyMC Docker Benchmark cover](assets/repo-cover.jpg)

Docker launch scripts for comparing two PolyMC Minecraft instances with strict
per-instance CPU and memory limits.

This repo was created to compare:

- Distance Horizon: `distance-horizon-21-1-2`
- Voxy: `voxy-26-1-2`

The important result from the June 2026 setup was that Docker CPU pinning worked
cleanly: each Minecraft JVM can use one full, separate CPU core.

## What This Repo Does

The scripts run PolyMC inside GUI-capable Docker containers, not headless
containers. The game windows appear on the normal Linux desktop.

Each configured instance gets:

- one Docker container,
- one configured CPU set,
- one Docker memory limit,
- one stable Docker hostname shown in Minecraft's `<@...>` window-title suffix,
- PolyMC Java and memory settings pre-seeded from `start-config.json`.

This avoids the old host-side `taskset` approach where PolyMC process reuse made
the actual Minecraft Java process harder to isolate.

## What Is Not In This Repo

This repo does not include Minecraft, PolyMC account data, worlds, mods, assets,
or libraries.

The runner mounts the live host PolyMC data directory:

```text
~/.local/share/PolyMC
```

That directory is expected to already contain the configured PolyMC instances,
accounts, assets, libraries, and Minecraft versions.

## Files

- `Dockerfile.polymc`: Arch Linux based runtime image for PolyMC/Minecraft.
- `start-config.json`: benchmark configuration.
- `start-docker-polymc.sh`: shared runner for one configured instance.
- `start-docker-both.sh`: convenience script for both instances.
- `assets/repo-cover.jpg`: small repository cover image used by this README.
- `README.md`: this setup guide.

## Requirements

Expected host setup:

- Linux desktop session with a working display.
- Docker installed and usable by the current user.
- PolyMC installed on the host at `/usr/bin/polymc`.
- PolyMC data available at `~/.local/share/PolyMC`.
- `python3`.
- `xauth`.
- `/dev/dri` GPU devices for Mesa/OpenGL acceleration.

The original working machine used:

- Manjaro/Arch-style host packages.
- PolyMC `7.0`.
- Java `25` at `/usr/lib/jvm/java-25-openjdk/bin/java`.
- Wayland desktop with Xwayland available through `DISPLAY=:1`.
- AMD Mesa GPU path through `/dev/dri`.

NVIDIA-only systems or non-Arch hosts may need Dockerfile/runtime changes.

## Host PolyMC Setup

Before using this repo on a fresh machine, open PolyMC normally once on the host
and make sure these instances exist:

```text
~/.local/share/PolyMC/instances/distance-horizon-21-1-2
~/.local/share/PolyMC/instances/voxy-26-1-2
```

Also confirm the host has the PolyMC launcher files that the container mounts:

```bash
ls -l /usr/bin/polymc
ls -l /usr/share/jars/JavaCheck.jar
ls -l /usr/share/jars/NewLaunch.jar
```

If the PolyMC package changes its library ABI, the runner may also need an
updated compatibility mount. In the original setup it mounts:

```text
/usr/lib/libquazip1-qt6.so.1.5.0
```

## Config

Edit `start-config.json` to change CPU cores, RAM, Java path, profile names, or
window-title tags.

Current config:

```json
{
  "settings": {
    "ram_gb": 4,
    "min_ram_mb": 512,
    "java_path": "/usr/lib/jvm/java-25-openjdk/bin/java"
  },
  "instances": {
    "distance_horizon": {
      "name": "Distance Horizon",
      "profile": "distance-horizon-21-1-2",
      "window_title": "distance-horizon",
      "cpu_cores": [0]
    },
    "voxy": {
      "name": "Voxy",
      "profile": "voxy-26-1-2",
      "window_title": "voxy",
      "cpu_cores": [1]
    }
  }
}
```

Fields:

- `settings.ram_gb`: max Java heap and Docker memory limit in GB.
- `settings.min_ram_mb`: min Java heap in MB.
- `settings.java_path`: Java binary path written into PolyMC config.
- `instances.<key>.name`: display label used by the scripts.
- `instances.<key>.profile`: PolyMC instance ID passed to `polymc --launch`.
- `instances.<key>.window_title`: Docker hostname shown in Minecraft's in-game
  `<@...>` title suffix.
- `instances.<key>.cpu_cores`: Docker `--cpuset-cpus` list.

`window_title` must be a valid Docker hostname: letters, numbers, and hyphens,
with no leading or trailing hyphen.

## Quick Start

Build the image:

```bash
./start-docker-polymc.sh build
```

Dry-run one instance:

```bash
START_DRY_RUN=1 ./start-docker-polymc.sh distance_horizon
START_DRY_RUN=1 ./start-docker-polymc.sh voxy
```

Run one instance:

```bash
./start-docker-polymc.sh distance_horizon
./start-docker-polymc.sh voxy
```

Run both instances in parallel:

```bash
./start-docker-both.sh
```

Run both detached and replace old benchmark containers:

```bash
START_DOCKER_DETACH=1 START_DOCKER_REPLACE=1 ./start-docker-both.sh
```

Run both one after another:

```bash
./start-docker-both.sh series
```

## How The Docker Runner Works

`start-docker-polymc.sh` does the following:

- reads `start-config.json`,
- optionally builds `Dockerfile.polymc`,
- pre-seeds PolyMC Java and memory settings,
- creates a per-container temporary `polymc.cfg`,
- sets a stable per-instance Docker hostname,
- forwards X11/Xwayland with a temporary Xauthority file,
- mounts `/dev/dri` for Mesa/OpenGL acceleration,
- mounts PulseAudio/PipeWire Pulse socket when available,
- mounts live `~/.local/share/PolyMC`,
- mounts the host PolyMC binary and launcher jars read-only,
- starts `polymc --launch <profile>`,
- applies Docker `--cpuset-cpus`, `--memory`, and `--memory-swap`.

The per-container `polymc.cfg` matters because both containers share the same
live PolyMC directory, but each container needs a different `LastHostname` so
the Minecraft window title can identify the mod:

```text
Minecraft* 26.1.2 - Singleplayer <@distance-horizon>
Minecraft* 26.1.2 - Singleplayer <@voxy>
```

## Environment Variables

Optional variables:

- `POLYMC_DOCKER_IMAGE`: Docker image tag. Default: `polymc-benchmark:latest`.
- `POLYMC_HOME`: PolyMC data directory. Default: `~/.local/share/PolyMC`.
- `START_DRY_RUN=1`: print the Docker command without launching.
- `START_DOCKER_DETACH=1`: run containers in the background.
- `START_DOCKER_HOSTNAME=<name>`: override the configured hostname/window tag.
- `START_DOCKER_REPLACE=1`: remove an existing same-name container before launch.
- `START_DOCKER_SKIP_BUILD=1`: skip image build.
- `START_DOCKER_SKIP_CONFIG=1`: skip PolyMC config pre-seeding.

## Verification

Check running containers:

```bash
docker ps --filter name=polymc-benchmark
```

Check CPU and memory usage:

```bash
docker stats polymc-benchmark-distance-horizon polymc-benchmark-voxy
```

Check effective CPU sets:

```bash
docker exec polymc-benchmark-distance-horizon cat /sys/fs/cgroup/cpuset.cpus.effective
docker exec polymc-benchmark-voxy cat /sys/fs/cgroup/cpuset.cpus.effective
```

Check Java processes inside containers:

```bash
docker exec polymc-benchmark-distance-horizon ps -eo pid,psr,comm,args
docker exec polymc-benchmark-voxy ps -eo pid,psr,comm,args
```

Expected result:

- Distance Horizon container uses cpuset `0`.
- Voxy container uses cpuset `1`.
- Minecraft JVM args include `-Xms512m -Xmx4096m`.
- PolyMC setup wizard does not ask for Java/memory every run.
- In-game window title shows each configured `window_title` tag.

## Troubleshooting

### GUI does not open

Check:

```bash
echo "$DISPLAY"
ls -ld /tmp/.X11-unix
command -v xauth
```

The runner uses X11/Xwayland forwarding, not native Wayland forwarding.

### OpenGL is slow or broken

Check:

```bash
ls -l /dev/dri
docker exec polymc-benchmark-distance-horizon glxinfo -B
```

The current image is tuned for Mesa/AMD-style `/dev/dri` acceleration.

### Minecraft cursor stays visible in game

The image includes `libxcursor`, `adwaita-cursors`, and
`XCURSOR_THEME=Adwaita`. Those were needed for GLFW cursor hiding to work
inside Docker.

### PolyMC asks the Java/memory setup questions again

Run without `START_DOCKER_SKIP_CONFIG`. The runner writes:

- `IgnoreJavaWizard=true`
- `JavaPath=<settings.java_path>`
- `MinMemAlloc=<settings.min_ram_mb>`
- `MaxMemAlloc=<settings.ram_gb * 1024>`
- per-container `LastHostname=<window_title>`

### Instance names changed

Update `instances.<key>.profile` in `start-config.json` to match the folder name
under `~/.local/share/PolyMC/instances`.

## Re-running In The Future

When revisiting this benchmark later:

1. Install Docker and PolyMC on the host.
2. Restore or recreate the two PolyMC instances.
3. Confirm Java path in `start-config.json`.
4. Confirm CPU indexes with `nproc` or `lscpu`.
5. Run `./start-docker-polymc.sh build`.
6. Run `START_DRY_RUN=1 ./start-docker-both.sh`.
7. Run `START_DOCKER_DETACH=1 START_DOCKER_REPLACE=1 ./start-docker-both.sh`.
8. Verify with `docker stats` and cpuset checks above.

The key design choice to preserve is one Minecraft profile per Docker container,
with Docker handling CPU and memory isolation.
