# Dotflake

Dotflake is a Nix flake for [NixOS host configurations](hosts/) and the
[standalone Home Manager profile](users/hrosten/home.nix) for `hrosten` on
non-NixOS systems.

## Managed Hosts

| Host | Purpose |
|------|---------|
| `x1` | ThinkPad X1 Carbon |
| `t480` | ThinkPad T480 |
| `t14s` | ThinkPad T14s |
| `nocturn` | Headless server (Ryzen 9 5950X, 64 GB RAM) |
| `generic` | VM-focused profile used for local and CI testing |

All hosts use `pkgs.linuxPackages_latest` from the locked nixpkgs input. Updating
that input advances the kernel along with the other system packages.

## Quick Start

```bash
git clone https://github.com/henrirosten/dotflake.git
cd dotflake
```

Inspect available outputs:
```bash
nix flake show --all-systems
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the development shell, validation
commands, and contribution conventions.

## NixOS Usage

Build:
```bash
nixos-rebuild build --flake .#<host>
```

Apply (local):
```bash
sudo nixos-rebuild switch --flake .#<host>
```
Typical local hosts: `x1`, `t480`, `t14s`

Show the deployed dotflake revision on a host:
```bash
nixos-version --configuration-revision
```
This reports the git revision (or dirty revision) of the flake the system was built from.

### GPU Hang Diagnostics

See [GPU Hang Diagnostics](docs/gpu-hang-diagnostics.md) for capturing i915
hangs before reboot and reviewing logs after recovery.

## Remote Deployment

`scripts/deploy.sh` deploys to remote hosts by resolving their IP via MAC address lookup (ARP cache, falling back to nmap subnet scan).

```bash
./scripts/deploy.sh nocturn              # deploy (switch)
./scripts/deploy.sh nocturn dry-activate # dry run
./scripts/deploy.sh --list               # show host IPs
./scripts/deploy.sh --help               # full usage
```

## VM Apps

Use `nix run .#<host>-vm` to start a [managed host](#managed-hosts) in QEMU.

```bash
nix run .#generic-vm
nix run .#generic-vm -- --help
```

VM disks are deleted on exit by default. Use `--keep-disk` to persist a disk and
`--share-dir` to mount a host directory read-only.
See the [VM apps guide](docs/vm-apps.md) for resource overrides, directory
sharing, and graphical apps over SSH.

## Agent VMs

Run a coding agent in a VM and bring changes back as Git commits for review.
From the dotflake checkout, use `--project` to select the project's Git repository.

```bash
nix run .#dotflake-vm -- --project /path/to/project --auth codex --exec codex
```

Run `agent-export` in the guest. From the dotflake checkout on the host, import
and review the export for the same project.

```bash
nix run .#dotflake-agent -- import --project /path/to/project
nix run .#dotflake-agent -- review --project /path/to/project
```

After reviewing the changes, run the printed `git merge` command from the
project checkout.

See the [Agent VMs guide](docs/agent-vms.md) for the full workflow, credentials,
instance management, and networking.

### Local Model Agent VM

The self-contained local model launchers run Pi and Qwen inference inside the
VM, while `dotflake-remote-vm-nocturn` relays Pi over `AF_VSOCK` to the
`llama-cpp` service on Nocturn's loopback. The guests start without a network
device by default.

| Launcher | Model | Inference | Instance | RAM | vCPUs |
| --- | --- | --- | --- | ---: | ---: |
| `dotflake-local-vm` | Qwen3.5-4B | in-VM | `local` | 8 GiB | 4 |
| `dotflake-local-vm-nocturn` | Qwen3.6-35B-A3B | in-VM | `local-nocturn` | 44 GiB | 16 |
| `dotflake-remote-vm-nocturn` | Qwen3.6-35B-A3B | Nocturn host (`vsock`) | `remote-nocturn` | 8 GiB | 4 |

![Where each agent VM launcher runs its model, how the agent reaches it, and the default memory limits](docs/agent-vm-launchers.svg)

From the dotflake checkout, build a self-contained launcher and model while
online using a named `--out-link` so `nix-gc` retains the full runnable closure
for offline use:

```bash
mkdir -p "$HOME/.local/state/dotflake"
nix build .#dotflake-local-vm --out-link "$HOME/.local/state/dotflake/local-vm"
"$HOME/.local/state/dotflake/local-vm/bin/dotflake-local-vm" --project /path/to/project
```

Use the matching `--instance` when you import and review.
See [local model usage](docs/agent-vms.md#local-model-agent-vm) for Pi commands
and guest settings.

### Nocturn Host Inference from a Laptop

On Nocturn, provision the pinned weight outside `/nix/store` once and start the
loopback service:

```bash
sudo dotflake-models sync
sudo systemctl start llama-cpp
```

From a workstation (`x1` or `t14s`), tunnel Nocturn's loopback inference port
over SSH and launch the offline agent VM directly against your local project
checkout:

```bash
ssh -N -L 127.0.0.1:18080:127.0.0.1:18080 nocturn
nix run .#dotflake-remote-vm-nocturn -- --project /path/to/project
```

See the [Nocturn host inference guide](docs/agent-vms.md#nocturn-host-inference-and-laptop-vm)
for details and the self-contained fallback launcher.

## Standalone Home Manager (Ubuntu and similar)

Install Nix (automatic mode):
```bash
./bootstrap-nix.sh
```

`bootstrap-nix.sh` also supports explicit modes:
```bash
./bootstrap-nix.sh auto
./bootstrap-nix.sh multi
./bootstrap-nix.sh single
```

Apply profile:
```bash
nix-shell
home-manager switch --flake .#hrosten
```

## Coding Agent CLIs

`modules/home/llm-agents.nix` installs Antigravity CLI, Codex, Claude Code, and
GitHub Copilot CLI from [`numtide/llm-agents.nix`](https://github.com/numtide/llm-agents.nix).
Dependabot bumps it with the other flake inputs; to update only the agents, run
`nix flake update llm-agents`.

Prebuilt agents come from the Numtide cache in `flake/agent-cache.conf`. If a
NixOS host doesn't have the cache configured yet, load it for the first switch
so Codex isn't compiled from source (`nix-shell` already does this for
standalone Home Manager):

```bash
export NIX_CONFIG="$(cat flake/agent-cache.conf)"
sudo --preserve-env=NIX_CONFIG nixos-rebuild switch --flake .#<host>
```

## VPN

The `vpn` launcher expects:
- a local SOPS file at `~/.config/dotflake/secrets/vpn.yaml`
- an age key at `~/.config/sops/age/keys.txt`
- the Home Manager profile to be applied with `home-manager switch --flake .#hrosten`

Usage:
```bash
vpn list
vpn <profile>
```

To modify the local VPN secrets, edit `~/.config/dotflake/secrets/vpn.yaml` with `sops`, then reapply `home-manager switch --flake .#hrosten`. On NixOS systems where Home Manager is applied through the system configuration, `nixos-rebuild switch --flake .#<host>` also picks up the change.

See [VPN in a VM](docs/vm-apps.md#vpn-in-a-vm) for guest setup.
