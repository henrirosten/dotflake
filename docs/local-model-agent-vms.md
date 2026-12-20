# Local Model Agent VMs

The local model launchers run the [Agent VMs](agent-vms.md) workflow with the
Pi agent and a local model instead of a hosted agent. The self-contained
launchers run inference inside the VM, while `dotflake-remote-vm-nocturn`
relays Pi over `AF_VSOCK` to the `llama-cpp` service on Nocturn's loopback. The
guests start without a network device by default.

| Launcher | Model | Inference | Instance | RAM | vCPUs |
| --- | --- | --- | --- | ---: | ---: |
| `dotflake-local-vm` | Gemma-4-E4B-it | in-VM | `local` | 12 GiB | 4 |
| `dotflake-local-vm-nocturn` | Qwen4-35B-A3B | in-VM | `local-nocturn` | 44 GiB | 16 |
| `dotflake-remote-vm-nocturn` | Qwen4-35B-A3B | Nocturn host (`vsock`) | `remote-nocturn` | 8 GiB | 4 |

![Where each agent VM launcher runs its model, how the agent reaches it, and the default memory limits](agent-vm-launchers.svg)

All local model launchers require KVM and use the same export, import, and
review workflow as `dotflake-vm`. Use the matching `--instance` when you import
and review.

## Laptop VM

`dotflake-local-vm` runs Gemma-4-E4B-it (`UD-Q4_K_XL`) with its companion MTP
draft model (`draft-mtp`, `spec-draft-n-max = 2`) on the CPU with an 8192-token
context and a 1024 MiB prompt cache (`cache-ram`). The 12 GiB default guest
gives the model service a 9 GiB cap (`75%`), leaving room for the task and OS.

Run these commands from the dotflake checkout:

```bash
# Once, while online: fetch the VM and the model (about 5.22 GB) and pin a GC root.
mkdir -p "$HOME/.local/state/dotflake"
nix build .#dotflake-local-vm --out-link "$HOME/.local/state/dotflake/local-vm"
# Start the agent offline directly from the pinned build link.
"$HOME/.local/state/dotflake/local-vm/bin/dotflake-local-vm"
```

To work on another repository, pass `--project /path/to/project` (or use
`nix run --offline .#dotflake-local-vm -- --project /path/to/project`).

By default the guest has no network device, so even guest root cannot reach the
network, and builds and tests in the guest can use only what the VM includes.
`--network online` gives the same filtered internet access as `dotflake-vm`,
with inference still running inside the guest. `dotflake-vm` also accepts
`--network offline`.

`local-agent` provides default VM guidance through Pi's agent-directory
`APPEND_SYSTEM.md`: passwordless `sudo` is available for the task, the project
is in `/work`, and network availability is inferred from the guest's default
routes at startup. When a non-loopback interface exists, the launcher waits up
to five seconds for a route. If none appears, the prompt says networking may
still be starting. Offline guests without a network interface skip this wait.
The generated default is refreshed on each launch. Existing user prompt files
are preserved; a trusted project's `.pi/APPEND_SYSTEM.md` takes precedence over
the agent-directory file, following Pi's normal behavior.

The console starts Pi. Exit it for a shell (press Ctrl-C twice), then run
`local-agent` to restart it or `local-agent --print 'Explain this project'` for a
single request; `--exec bash` starts a shell instead. Run `agent-export` in the
guest, then name the instance from the project repository on the host:

```bash
dotflake-agent import --instance local
dotflake-agent review --instance local
```

The launcher rejects `--auth` and cannot use `dotflake-vm` instances, so it does
not copy agent credentials into the guest. The current branch is still sent to
the guest with its history, including any committed secrets. Pi sessions persist in
`~/.local/share/dotflake/local-agent` in the guest. If Pi cannot reach the
model, check `journalctl -u llama-cpp`.

## Nocturn Host Inference from a Laptop

Nocturn serves the `nocturn` profile from
[local-model-profiles.nix](../flake/local-model-profiles.nix) with
`llama-cpp.service` on `127.0.0.1:18080` and unloads the model after 15 idle
minutes. The weights live outside `/nix/store` in
`/var/lib/llama-models/<sha256>/`, named after a hash of the parts' checksums,
so CI and `./scripts/deploy.sh nocturn` never fetch 35 GB.

Deploys succeed before the weights exist; the service does not start until
they are installed. Install them on Nocturn. An interrupted download resumes
on the next run, and a run after installation verifies the files:

```bash
sudo dotflake-models sync
# Or copy both GGUF parts from a local directory: sudo dotflake-models sync /path/to/dir
sudo systemctl start llama-cpp
```

After a model change, remove the previous model's directory under
`/var/lib/llama-models/`; nothing deletes it automatically. `dotflake-models`
without arguments prints the current directory.

From a laptop (`x1` or `t14s`), forward Nocturn's loopback port over SSH and
run `dotflake-remote-vm-nocturn` against your local repository checkout:

```bash
# Terminal 1 (laptop): tunnel only the loopback inference port
ssh -N -L 127.0.0.1:18080:127.0.0.1:18080 nocturn

# Terminal 2 (laptop, in the dotflake checkout): run the offline VM
nix run .#dotflake-remote-vm-nocturn -- --project /path/to/project
```

The guest (8 GiB RAM / 4 vCPUs) has no network device by default and reaches the
inference server through a `socat` relay on each side of an `AF_VSOCK` channel.
The server runs with `--no-slots`, so a guest cannot read other sessions'
prompts. Export, import, review, and merge happen directly on the laptop:

```bash
# Laptop, in /path/to/project:
dotflake-agent import --instance remote-nocturn
dotflake-agent review --instance remote-nocturn
git merge <commit-id-from-review>
```

You can also run `dotflake-remote-vm-nocturn` directly on Nocturn without an
SSH tunnel (it connects straight to Nocturn's `127.0.0.1:18080`).

## Self-Contained VM on Nocturn

To keep llama-server and the requests it parses inside the guest, use the
self-contained `dotflake-local-vm-nocturn` launcher. On Nocturn,
leave at least 8 GiB of host memory outside the guest. The Qwen4-35B-A3B
profile uses a 131,072-token context, a 16,384-token output limit, eight
generation threads, 16 prompt-processing threads, a 38 GiB model-service cap with
`MemorySwapMax=0`, and a 44 GiB / 16 vCPU guest. llama-server reads the
model's n-gram embedding table, the second GGUF part, from disk on demand and
drafts tokens with the model's multi-token prediction head. Pi is ready about
half a minute after launch. Model settings for all launchers are in
[local-model-profiles.nix](../flake/local-model-profiles.nix).

Bring the project checkout on Nocturn up to date. Connect by SSH and start
`tmux` to keep the guest console alive if the connection drops. Build and run
the launcher from the dotflake checkout on Nocturn with a named `--out-link`
to keep the closure pinned across `nix-gc`.

```bash
# Once, while online: fetch the VM and the model (about 35.2 GB).
mkdir -p "$HOME/.local/state/dotflake"
nix build .#dotflake-local-vm-nocturn \
  --out-link "$HOME/.local/state/dotflake/local-vm-nocturn"
# Start the agent on the project offline.
"$HOME/.local/state/dotflake/local-vm-nocturn/bin/dotflake-local-vm-nocturn" \
  --project /path/to/project
```

Work with Pi in the guest, then run `agent-export` and `sudo poweroff`. The
model server listens only on the guest's loopback interface. Pi settings
persist in the `local-nocturn` instance. Name that instance when importing and
reviewing on Nocturn. Fetch the reviewed result from your workstation.

```bash
# Nocturn, in /path/to/project:
dotflake-agent import --instance local-nocturn
dotflake-agent review --instance local-nocturn
git merge <commit-id-from-review>
# Workstation, in your clone of the project:
git fetch ssh://nocturn/path/to/project <branch>
git merge --ff-only FETCH_HEAD
```
