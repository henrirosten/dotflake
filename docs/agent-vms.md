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

## Local Model Agent VMs

To run the Pi agent against a local Qwen model instead of a hosted agent, see
[Local Model Agent VMs](local-model-agent-vms.md).
