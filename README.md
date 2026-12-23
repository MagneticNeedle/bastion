# bastion

Smolvm project machines built from a shared pi base.

## Bases

- `Smolfile` -> `pi-base`: node 22, pi, uv, curl-impersonate, baked `~/.pi/agent/npm` packages, and git config. Pi user config is not baked in.
- `Smolfile.docker` -> `docker-base`: `pi-base` plus Docker CE/Compose. See `DOCKER.md`.

## newmachine

`newmachine` is stowed from `dotfiles/hosts/dev-linux/bin/.local/bin/newmachine` to `~/.local/bin/newmachine`.

Create and start a project machine from a packed base:

```bash
newmachine <name> [--docker] [--shell] [extra smolvm machine create args...]
```

The project directory is mounted at its host absolute path, which is also the machine's workdir. `--docker` uses `docker-base` and adds the Docker data volumes. Per-project additions to the packed base come from `./.smolvm/config.toml` (not the root `Smolfile`): `[network]` grants are added with `machine update`, and `[dev] volumes` (or top-level `volumes` if `[dev]` unset) are passed as `-v`; mounts whose guest path is already used by `newmachine` are skipped. `$VAR`/`${VAR}`/`$$` expand from the host environment. Unknown keys fail. Set `SMOLVM_PROJECT_CONFIG` to another path or empty to disable. See `DOCKER.md` for egress details.

### Pi config from dotfiles

`newmachine` mounts two host paths read-write at the same absolute path in the guest:

- `$HOME/.pi/agent` — the host's stowed config tree
- `$dotfiles` — covers the shared `pi` package and the `hosts/$host/pi` override

`$dotfiles` defaults to `$HOME/dotfiles` (`SMOLVM_DOTFILES_DIR` overrides it). `$host` defaults to `<user>-<os>` like `install.sh` (`SMOLVM_DOTFILES_HOST` overrides it).

Mounting `$dotfiles` as one path instead of one mount per pi package saves virtio-fs devices: each `-v` consumes a virtio IRQ slot, and smolvm's x86_64 budget allows only a handful. The project directory is the third fixed mount. Parent directories in the guest are mountpoint scaffolding. The whole dotfiles tree is therefore visible in the guest, and mounts are read-write, so guest writes to tracked config affect the host dotfiles working tree and other consumers.

The host's `$HOME/.pi/agent/sessions` (created with mode 700 if missing) is exposed through the `$HOME/.pi/agent` mount and linked to `/root/.pi/agent/sessions` during post-start setup, so chat sessions survive recreation. Do not resume the same session in two live pi processes at once.

Before creating the machine, `newmachine` preflights the host's stowed config (`$HOME/.pi/agent`, the dotfiles pi packages, and required `settings.json`, `mcp.json`, `web-search.json`). If anything is missing or stale it fails with instructions to run `$dotfiles/install.sh <host>`; it never restows automatically.

After `smolvm machine start`, an idempotent `smolvm machine exec` setup links the allowlisted config from the mounted stowed tree into `/root/.pi/agent/`:

- single files: `settings.json`, `mcp.json`, `web-search.json`, `AGENTS.md`, `AGENTS.override.md`, `SYSTEM.md`, `APPEND_SYSTEM.md`, `keybindings.json`, `models.json`
- whole directories: `themes/`, `prompts/`, `skills/`, `extensions/`, `sessions/`

Absent optional files are skipped; missing required config fails loudly. The pack's placeholder `extensions/` directory is replaced by the link. Tracked edits and host restows appear after pi restart or `/reload` without rerunning guest setup. Whole-directory guest writes land in the host's stowed tree and are not automatically tracked in dotfiles.

Machine-local state stays unsymlinked and is not mounted, including `auth.json`, `mcp-auth.json`, `models-store.json`, `web-search-cache/`, `pi-subagents/`, `tmp/`, `npm/`, and other unlisted entries.

## Secrets

`$HOME/.config/smolvm/secrets/` (override `SMOLVM_SECRETS_DIR`) must contain:

- `opencode-api-key`
- `github-basic-auth`
- `tinyfish-api-key`

TinyFish is passed to the guest as `TINYFISH_API_KEY` and scoped by credential to `api.search.tinyfish.ai` and `api.fetch.tinyfish.ai`. The `dev-linux` dotfiles override references `$TINYFISH_API_KEY`; the real key stays on the host. Create or rotate it with:

```bash
mkdir -p ~/.config/smolvm/secrets && chmod 700 ~/.config/smolvm/secrets
printf '%s\n' 'YOUR_TINYFISH_KEY' > ~/.config/smolvm/secrets/tinyfish-api-key
chmod 600 ~/.config/smolvm/secrets/tinyfish-api-key
```

Secrets are attached at create time, so recreate the machine after rotating.

## Rebuild and recreate

After changing `Smolfile`, back up existing artifacts, rebuild/repack `pi-base` from `Smolfile`, then rebuild `docker-base` from the new `pi-base` (see `DOCKER.md`). Ensure `newmachine` is stowed from dotfiles (`cd ~/dotfiles && ./install.sh dev-linux`) and recreate existing machines from the new packs.

Recreation is clean: sessions survive through the host sessions mount, but MCP OAuth does not. Do not restore `mcp-auth.json`; repeat MCP OAuth when needed.

Path overrides: `SMOLVM_PI_BASE`, `SMOLVM_DOCKER_BASE`, `SMOLVM_SECRETS_DIR`, `SMOLVM_DOTFILES_DIR`, `SMOLVM_DOTFILES_HOST`.
