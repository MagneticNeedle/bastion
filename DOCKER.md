# Docker project machines (`--docker`)

Project machines normally come from the packed `pi-base` artifact (node 22 + pi).
Docker projects use a second packed base, **`docker-base`**, which is `pi-base` plus
Docker CE/Compose. Plain `pi-base` machines stay light and unchanged; only machines
created with `newmachine <name> --docker` carry and run Docker.

- `Smolfile` — unchanged, builds `pi-base`.
- `Smolfile.docker` — Docker-only layer, built **on top of** `pi-base.smolmachine`.
- `newmachine --docker` — creates from `docker-base.smolmachine` and attaches Docker's
  two disk volumes. It uses the same dotfiles pi config mounts, host stow preflight,
  post-start config links, and TinyFish credential as plain machines (see `README.md`).
- Host Docker (`docker.service` / `docker.socket`) stays **disabled and stopped**; the
  daemon lives inside each Docker machine instead.

Platform: verified by upstream smolvm (docker-in-machine packet) on Linux x86_64;
this host is smolvm 1.42.0 on Linux x86_64.

## Why this shape

- `pi-base` stays small and fast — no Docker, no `dockerd` on non-Docker projects.
- `docker-base` is layered on `pi-base`, so the pi/node/uv toolchain has a single
  source (`Smolfile`) and cannot drift between the two bases.
- `docker-base` is packed with Docker installed, so creating a project Docker machine
  does no apt install — only the two disk volumes are added at create time.
- Docker's data directories live on the machine's ext4 disk (`/dev/vda`), never the
  overlay rootfs: overlayfs rejects the ramfs-backed rootfs as an upper dir for
  Docker's nested overlay, and nested `docker run` fails confusingly later otherwise.

## Build / repack `docker-base` (host side)

Run from this repo on the smolvm host. Rebuild whenever `pi-base` is rebuilt.

```bash
# 1. Create the build machine from the packed pi-base + the Docker layer.
smolvm machine create --name docker-base-build \
  --from "$HOME/smolvm/pi-base.smolmachine" -s ./Smolfile.docker

# 2. First start runs init (installs Docker CE, Compose, buildx) and then starts
#    dockerd via the workload entrypoint.
smolvm machine start --name docker-base-build
smolvm machine exec --name docker-base-build -- docker --version
smolvm machine exec --name docker-base-build -- docker compose version
smolvm machine exec --name docker-base-build -- docker info --format '{{.ServerVersion}}'

# 3. Stop and pack (two files; keep the stub and sidecar together).
smolvm machine stop --name docker-base-build
smolvm pack create --from-vm docker-base-build --output ./docker-base
mv ./docker-base ./docker-base.smolmachine "$HOME/smolvm/"
```

What the pack carries: the pi-base rootfs plus the Docker packages and
`/usr/local/bin/start-dockerd`; the `entrypoint` (so `dockerd` starts on every boot),
the egress allowlist, CPU/memory. What it does **not** carry: disk volumes, so
`newmachine --docker` passes `-v /var/lib/docker -v /var/lib/containerd` at create.

`init` on the build machine runs on its first start only (the pack has no first-start
init of its own). `start-dockerd` is the machine workload on every start — that is
what replaces `init` after a stop/start.

## Create a Docker project machine

From the project directory (mounted at its host absolute path):

```bash
cd ~/projects/<project>
newmachine <name> --docker
```

`newmachine --docker` differs from the normal path only in:
- `--from "$HOME/smolvm/docker-base.smolmachine"` instead of `pi-base.smolmachine`
- adds `-v /var/lib/docker -v /var/lib/containerd` to `machine create`

Extra create flags pass straight through, e.g.:

```bash
newmachine <name> --docker --mem 3072 --storage 40
```

Path overrides: `SMOLVM_PI_BASE`, `SMOLVM_DOCKER_BASE`, `SMOLVM_SECRETS_DIR`,
`SMOLVM_DOTFILES_DIR`, `SMOLVM_DOTFILES_HOST`.

## Egress allowlist

The allowlist is baked into the pack (manifest `dns_filter_hosts`) and inherited by
every machine created from it. Requests fail closed: a pull/build from a host not on
the list fails.

`Smolfile.docker` repeats the pi-base hosts and adds:

| Host | Covers |
|---|---|
| `docker.io` | `auth.docker.io`, `registry-1.docker.io`, `index.docker.io` |
| `docker.com` | `download.docker.com`, `production.cloudflare.docker.com` (Docker Hub blob CDN) |

`ghcr.io` is already in the pi-base list. Common extras are listed commented in
`Smolfile.docker` (`quay.io`, `gcr.io`, `registry.k8s.io`, `mcr.microsoft.com`,
`public.ecr.aws`); uncomment and rebuild `docker-base` to bake them in.

A Smolfile's `allow_hosts` **replaces** the packed list as a unit, which is why
`Smolfile.docker` repeats the pi-base hosts. Ways to add hosts:

- **Per project folder (added by `newmachine`):** put a `.smolvm/config.toml` in
  the project directory with only the additions you need. `newmachine` reads
  `[network]` `allow_hosts`, `allow_host_patterns`, `allow_cidrs` and
  `allow_udp` and applies them additively with `smolvm machine update` before
  `machine start`; it also reads `volumes` mounts from `[dev] volumes` (or
  top-level `volumes` when `[dev]` has none). Unknown keys fail. For example:

  ```toml
  [network]
  allow_host_patterns = ["*.smolmachines.com"]

  [dev]
  volumes = ["$HOME/dotfiles:/dotfiles"]
  ```

  `allow_host_patterns = ["*.smolmachines.com"]` permits subdomains only;
  `allow_hosts = ["smolmachines.com"]` permits the domain and its subdomains.
  Override the file with `SMOLVM_PROJECT_CONFIG=<path>` or set it empty to
  disable. This is a `newmachine` convention, not a built-in smolvm feature:
  smolvm itself only reads a Smolfile passed with `-s`, and a `create -s`
  Smolfile still replaces the packed allow list rather than extending it.
- **Per project, plain smolvm:** commit a full project `Smolfile` and run
  `smolvm machine create --name <name> -s Smolfile`; `newmachine` does not read
  that file. Keep personal paths and identity out of a shared one.
- **One machine, live:** `smolvm machine update --name <name> --allow-host <host>`
  (additive; applies live while the machine has an allow list).
- **Baked in for all:** add to `Smolfile.docker`, then rebuild/repack `docker-base`.

Builds inside containers (`apt`, `pip`, `npm` in a Dockerfile) use the same guest
allowlist as everything else, so add whatever those steps fetch (e.g. `ubuntu.com`,
`alpinelinux.org`, `cdn.jsdelivr.net`).

## Ports

- `newmachine` always passes `--auto-ports`. Every TCP port a process inside the
  machine listens on is published at the same number on the smolvm host's loopback
  (`127.0.0.1:<port>`) while it listens. Docker's userland proxy (`docker-proxy`)
  listens in the guest network namespace, so `docker run -p 8080:80` and Compose
  `ports:` entries are picked up automatically — keep `"userland-proxy": true`
  (Docker's default); with it off, nothing appears.
- Ports below 1024 are not auto-published — pin them explicitly with `-p` at
  `machine create` (`newmachine <name> --docker -p 80:8000`).
- A host port already in use is skipped rather than moved. Check with
  `smolvm machine status --name <name> --json | jq .auto_ports`.
- Published ports bind the **smolvm host's** loopback, not your laptop's. From the
  laptop, tunnel:

  ```bash
  ssh -L 8000:127.0.0.1:8000 <user>@<smolvm-host>
  # then http://127.0.0.1:8000/ on the laptop
  ```

## Memory and disk

- Default memory is the pack's 2048 MiB. Upstream verifies `dockerd` + a nested
  container at 2048 MiB; Compose builds can need more. Pass `--mem` at create:
  `newmachine <name> --docker --mem 3072`. 4096 previously failed to boot on this
  host (30 s readiness timeout); test 3072 first. Memory on Linux/macOS is a cap, not
  a reservation.
- Default storage disk is 20 GiB and holds Docker's volumes, images, containerd state
  and the writable rootfs overlay (the project dir is over virtiofs at its host path). If pulls/builds fill it, create with `--storage 40`.
- Disk volumes persist across `machine stop` / `machine start`; Docker images and
  build cache survive restarts, and `dockerd` starts again with the machine.

## Verify a Docker machine end to end

Inside the machine (`newmachine <name> --docker --shell`):

```bash
docker info --format '{{.ServerVersion}} {{.Driver}}'     # e.g. 29.x overlayfs or overlay2
df /var/lib/docker /var/lib/containerd                    # both must be /dev/vda
docker pull -q alpine
docker run --rm alpine echo NESTED_OK                     # NESTED_OK
docker run --rm --network=host alpine echo HOSTNET_OK     # HOSTNET_OK
```

After `smolvm machine stop --name <name>` then `smolvm machine start --name <name>`:
`docker info` answers again, `docker images` still lists `alpine`, and
`df /var/lib/docker` is still `/dev/vda`. (`smolvm machine start` prints
`Init already completed, skipping ...` — expected; the entrypoint restarts `dockerd`.)

Then a real project (run from the project's host path inside the machine):

```bash
cd ~/programming/<project>
docker compose build
docker compose up -d
docker compose ps
curl -fsS http://127.0.0.1:<port>/      # inside the machine
```

On the smolvm host: `curl -fsS http://127.0.0.1:<port>/` (auto-ports). On the laptop:
`ssh -L <port>:127.0.0.1:<port> <user>@<smolvm-host>` and open
`http://127.0.0.1:<port>/`.

### Results on this host

| Check | Result |
|---|---|
| `docker --version` / `docker compose version` | _to fill after host run_ |
| `docker info` (`ServerVersion`, driver) | _to fill_ |
| `df /var/lib/docker`, `/var/lib/containerd` → `/dev/vda` | _to fill_ |
| `docker run --rm alpine echo NESTED_OK` | _to fill_ |
| `docker run --rm --network=host alpine echo HOSTNET_OK` | _to fill_ |
| stop → start: `docker info`, `docker images`, `df` still `/dev/vda` | _to fill_ |
| Real project compose build + up + reachable (in machine / host / tunnel) | _to fill_ |
| Memory: 2048 works? 3072? 4096? | _to fill_ |

## Security notes

- A Docker daemon in the machine is root **inside the machine**; the VM boundary is
  what contains it. Treat the guest as untrusted for host resources and keep the
  egress allowlist scoped.
- `docker_socket = true` (guest `/var/run/docker.sock` bridged to a host path) is
  intentionally **off**: nothing on the host needs to drive the guest daemon while
  host Docker stays disabled. If you ever need it, enable it per machine rather than
  mounting the host's `/var/run/docker.sock` into a guest.
- `--network=host` inside the guest is the guest's network, which is fine and is what
  Testcontainers/Compose commonly needs.
- Host Docker stays disabled/stopped; confirm with
  `systemctl is-active docker.service docker.socket` (both `inactive`).

## Troubleshooting

- **`docker info` fails after start**: run `smolvm machine exec --name <name> -- dockerd`
  to see the error, or check that the machine was created from `docker-base` and with
  the two `-v` flags (`smolvm machine status --name <name> --json`).
- **`start` fails with `no more IRQs are available` / `Cannot initialize a MMIO Fs Device`**:
  too many `-v` mounts or disks for the VM's virtio IRQ slots. Each directory mount and
  Docker data disk uses one; drop project `[dev] volumes` or avoid `--docker` on this machine.
- **`docker run` fails later with overlay errors**: `/var/lib/docker` is not on
  `/dev/vda`; recreate the machine with `newmachine <name> --docker`.
- **pull/build DNS or TLS failures**: host not in the egress allowlist. Add it with
  `smolvm machine update --name <name> --allow-host <host>` (or bake it into
  `Smolfile.docker` and rebuild `docker-base`).
- **Port not reachable from laptop**: `127.0.0.1` is the smolvm host's loopback; use
  the ssh tunnel. Check `.auto_ports` on the machine status.
