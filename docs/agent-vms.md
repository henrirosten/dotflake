# Agent VMs

Run coding agents in a VM that never gets write access to a host checkout.
Work comes back as Git commits that you review and merge by commit ID.
The first launch clones the branch you start from into `/work` in the guest.
The host checkout is not shared. The guest can read the host's Nix store and the
launcher's transfer directories; the only host directory it can write to is its
export directory.
Each later launch sends the branch again, and the guest fetches it into
`host/<branch>` at boot without changing its own branches.
The instance keeps its home directory and `/work` across restarts.
Named instances let several agents work on the same project side by side.

## Launch and review

The Home Manager profile installs `dotflake-agent`, and the x1 host also
installs `dotflake-vm`. The [README quick start](../README.md#agent-vms) shows
how to run both through the flake with `--project /path/to/project`.

The launcher's help lists options and defaults.

```bash
nix run .#dotflake-vm -- --help
```

Commit host edits before launching an agent. The installed host commands
default to the current Git repository, so run them from the project checkout.

```bash
# Host: start the instance and run Codex in the guest checkout.
dotflake-vm --auth codex --exec codex
# Guest: after editing or committing in /work, export branches and uncommitted work.
agent-export
# Host: import, review, then merge the exact commit ID printed by review.
dotflake-agent import
dotflake-agent review
git merge <commit-id-from-review>
# Host: send newer commits to a running instance (each launch does this).
dotflake-agent push
# Guest: fetch them, then merge or rebase host/<branch> yourself.
agent-update
```

## Console and shutdown

`--exec` runs once after console login. Export with `agent-export` before
shutting down with `sudo poweroff`. To do both after Codex exits, use
`--exec 'codex; agent-export && sudo poweroff'`. QEMU's Ctrl-A x skips guest
shutdown and can lose recent writes.

The guest uses the host terminal size and `TERM` at startup. Later window
resizes affect only the host terminal.
Copilot supports wheel scrolling by default. If mouse support was disabled in
its saved settings, use `--mouse=on` to enable it again. Hold Shift while dragging
to select text with the host terminal. `--no-mouse` disables Copilot's own wheel
scrolling. Copilot uses OSC 52 to copy text. In terminals that ignore OSC 52,
such as GNOME Terminal (VTE), use Ctrl+Shift+C and Ctrl+Shift+V.

## Credentials

Existing credentials are kept unless you add `--auth-replace`.
The guest prompt shows `vm` followed by the providers that currently have
credentials in the guest, for example `vm codex copilot`.

Without `=FILE`, Codex uses `${CODEX_HOME:-$HOME/.codex}/auth.json`, Claude uses
`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json`, and Copilot uses
`COPILOT_GITHUB_TOKEN`, then the `copilot-cli` keyring entry. Missing defaults
print a note and continue. Use a file to select another account (`~/` expands to
`$HOME`); the last occurrence of a provider wins:

```bash
dotflake-vm --instance personal --auth codex=~/.codex-personal/auth.json
```

The launcher's `--auth` option does not import Antigravity CLI credentials.

Copilot files contain a token, exported as `COPILOT_GITHUB_TOKEN` in the guest.
Use a fine-grained PAT with only **Copilot Requests** permission. Store it with
`nix shell nixpkgs#libsecret -c secret-tool store --label='Copilot CLI' service copilot-cli`.
Broader tokens require explicit opt-in, such as `--auth copilot=<(gh auth token)`.

The bootstrap token lives under `/run` in the guest. Codex and Claude credentials
selected with `--auth` persist on the data disk until deleted inside the guest
or with `discard`. Omitting `--auth` does not revoke them.

## Instance management

```bash
dotflake-agent list
dotflake-agent discard --refs
```

`discard` requires the instance to be stopped and asks you to type its name.
Add `--refs` to remove its imported tracking refs as well. State lives under
`${XDG_STATE_HOME:-$HOME/.local/state}/dotflake/agents/`.

## Networking and host access

The guest reaches only the internet. Its traffic leaves through pasta and passt
in a host network namespace that blocks host, LAN, VPN/Tailscale, loopback,
link-local and multicast addresses, apart from DNS to the host's resolvers.
Host addresses and directly connected networks are read at launch.
The host enforces these restrictions and forwards zero ports. `review`
highlights flakes, `.envrc`, hooks, and CI because they can run code on the host
after a merge.

## Local Model Agent VM

All [local model launchers](../README.md#local-model-agent-vm) require KVM and
use the same export, import, and review workflow as `dotflake-vm`. The laptop
profile runs Qwen3.5-4B on the CPU with an 8192-token context. A small edit can
take a few minutes.

Run these commands from the dotflake checkout:

```bash
# Once, while online: fetch the VM and the model (about 3.14 GB) and pin a GC root.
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

## Nocturn Host Inference and Laptop VM

Nocturn serves the `nocturn` profile from
[local-model-profiles.nix](../flake/local-model-profiles.nix) with
`llama-cpp.service` on `127.0.0.1:18080` and unloads the model after 15 idle
minutes. The weights live outside `/nix/store` under
`/var/lib/llama-models/<sha256>/<filename>`, so CI and
`./scripts/deploy.sh nocturn` never fetch 22 GB.

Deploys succeed before the weights exist; the service does not start until
they are installed. Install them on Nocturn. An interrupted download resumes
on the next run, and a run after installation verifies the file:

```bash
sudo dotflake-models sync
# Or copy a local file: sudo dotflake-models sync /path/to/Qwen3.6-35B-A3B-UD-Q4_K_M.gguf
sudo systemctl start llama-cpp
```

From a laptop (`x1` or `t14s`), forward Nocturn's loopback port over SSH and
run `dotflake-remote-vm-nocturn` against your local repository checkout:

```bash
# Terminal 1 (laptop): tunnel only the loopback inference port
ssh -N -L 127.0.0.1:18080:127.0.0.1:18080 nocturn

# Terminal 2 (laptop): run the offline VM against your local checkout
nix run .#dotflake-remote-vm-nocturn -- --project /path/to/project
```

The guest (8 GiB RAM / 4 vCPUs) has no network device by default and reaches the
inference server through a `socat` relay on each side of an `AF_VSOCK` channel.
The server runs with `--no-slots`, so a guest cannot read other sessions'
prompts. Export, import, review, and merge happen directly on the laptop:

```bash
dotflake-agent import --instance remote-nocturn
dotflake-agent review --instance remote-nocturn
git merge <commit-id-from-review>
```

You can also run `dotflake-remote-vm-nocturn` directly on Nocturn without an
SSH tunnel (it connects straight to Nocturn's `127.0.0.1:18080`).

## Local Model Agent VM on Nocturn

To keep llama-server and the requests it parses inside the guest, use the
self-contained `dotflake-local-vm-nocturn` launcher. On Nocturn,
leave at least 8 GiB of host memory outside the guest. The Qwen3.6-35B-A3B
profile uses a 32,768-token context, an 8,192-token output limit, eight
generation threads, 16 prompt-processing threads, a 38 GiB model-service cap with
`MemorySwapMax=0`, and a 44 GiB / 16 vCPU guest. Pi is ready about half a
minute after launch. Model settings for all launchers are in
[local-model-profiles.nix](../flake/local-model-profiles.nix).

Bring the project checkout on Nocturn up to date. Connect by SSH and start
`tmux` to keep the guest console alive if the connection drops. Build and run
the launcher from the dotflake checkout on Nocturn with a named `--out-link`
to keep the closure pinned across `nix-gc`.

```bash
# Once, while online: fetch the VM and the model (about 22.1 GB).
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
