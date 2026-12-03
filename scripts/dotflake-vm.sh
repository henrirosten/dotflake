#!/usr/bin/env bash
set -euo pipefail
umask 077

ram_mb=@defaultRamMb@
cpus=@defaultCpus@
project=.
instance=@defaultInstance@
network=@defaultNetwork@
backend=@backend@
guest_exec="@defaultExec@"
upstream_port=@upstreamPort@
declare -A auth=()
auth_replace=0
instance_dir=""
auth_bootstrap_dir=""
runner_pid=""
network_pid=""
network_dir=""
relay_pid=""
guest_cid=""
tmp_raw=""
agent_locked=0

for variable in VM_HOST_SHARE_DIR VM_HOST_SHARE_DIRS NIX_DISK_IMAGE QEMU_OPTS; do
  if [[ -v $variable ]]; then
    echo "$variable is not supported by @launcherName@" >&2
    exit 2
  fi
done

while [ "$#" -gt 0 ]; do
  case "$1" in
  --project | --instance | --auth | --exec | --ram-mb | --cpus | --network)
    case "${2:-}" in
    "" | -*)
      echo "Invalid or missing value for $1" >&2
      exit 2
      ;;
    esac
    case "$1" in
    --project) project=$2 ;;
    --instance) instance=$2 ;;
    --exec) guest_exec=$2 ;;
    --ram-mb) ram_mb=$2 ;;
    --cpus) cpus=$2 ;;
    --network) network=$2 ;;
    --auth)
      provider=${2%%=*}
      case "$provider" in
      codex | claude | copilot) auth[$provider]=$2 ;;
      *)
        echo "Unknown auth provider: $2" >&2
        exit 2
        ;;
      esac
      ;;
    esac
    shift 2
    ;;
  --auth-replace)
    auth_replace=1
    shift
    ;;
  --help | -h)
    cat <<'EOF'
Usage: @launcherName@ [--instance NAME] [--project PATH] [OPTIONS]
  --instance NAME  Instance to start, created on first use
                   (per project; default: @defaultInstance@)
  --project PATH   Git repository the agent works on
                   (default: the repository containing the current directory)
  --auth PROVIDER[=FILE]
                   Provision codex, claude or copilot (repeatable; default: none)
  --auth-replace   Replace existing guest credentials for selected providers
  --exec CMD       Run CMD on the console after boot
  --ram-mb MB      RAM in MiB (default: @defaultRamMb@)
  --cpus N         Number of CPUs (default: @defaultCpus@)
  --network MODE   offline: no network device; online: filtered internet
                   (default: @defaultNetwork@)
Each launch sends the project's current branch; the guest fetches it into
host/<branch> at boot. The persistent data disk is 32 GiB. Shut down with
sudo poweroff: Ctrl-A x skips the guest shutdown and can lose recent writes.
Credentials persist until deleted in the guest or with dotflake-agent
discard. Copilot bootstrap tokens live under /run.
With --network online, the guest reaches only the internet: the host blocks
host, LAN, VPN, link-local and multicast addresses. No ports are forwarded.
Without FILE: codex uses ${CODEX_HOME:-$HOME/.codex}/auth.json;
claude uses ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json;
copilot uses COPILOT_GITHUB_TOKEN, then the copilot-cli keyring entry.
FILE may start with ~/ or name a pipe; Copilot files contain a token.
For repeated providers, the last --auth wins. Missing defaults are skipped.
EOF
    if [ "$backend" = local ]; then
      cat <<'EOF'
This launcher runs local-agent (Pi with a local @localModelName@) unless --exec is
given. It rejects --auth and --auth-replace, and dotflake-vm cannot use its
instances.
EOF
    elif [ "$backend" = remote ]; then
      cat <<'EOF'
This launcher runs local-agent (Pi with @localModelName@ on the host's
127.0.0.1:@upstreamPort@, over an AF_VSOCK relay) unless --exec is given. It
rejects --auth and --auth-replace, and dotflake-vm cannot use its instances.
EOF
    fi
    exit 0
    ;;
  *)
    echo "Unknown option or runner argument: $1" >&2
    exit 2
    ;;
  esac
done

if ! [[ $ram_mb =~ ^[1-9][0-9]*$ && $cpus =~ ^[1-9][0-9]*$ ]]; then
  echo "RAM and CPU counts must be positive integers" >&2
  exit 2
fi
case "$network" in
online | offline) ;;
*)
  echo "--network must be online or offline" >&2
  exit 2
  ;;
esac
if [[ $backend != cloud && (${#auth[@]} -gt 0 || $auth_replace -eq 1) ]]; then
  echo "@launcherName@ does not import credentials; omit --auth and --auth-replace" >&2
  exit 2
fi

# Validate explicit sources before resolving instance paths or preparing state.
for provider in "${!auth[@]}"; do
  case "${auth[$provider]}" in
  codex) file="${CODEX_HOME:-$HOME/.codex}/auth.json" ;;
  claude) file="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json" ;;
  copilot) file="" ;;
  *)
    file=${auth[$provider]#*=}
    [[ $file != \~/* ]] || file="$HOME/${file:2}"
    if [[ ! -r $file || -d $file ]]; then
      echo "--auth $provider: not a readable file: $file" >&2
      exit 2
    fi
    ;;
  esac
  auth[$provider]=$file
done

cleanup() {
  status="$?"
  trap - EXIT INT TERM
  if [ -n "$runner_pid" ]; then
    kill -TERM "$runner_pid" 2>/dev/null || true
    wait "$runner_pid" 2>/dev/null || true
  fi
  if [ -n "$relay_pid" ]; then
    kill -TERM "$relay_pid" 2>/dev/null || true
    wait "$relay_pid" 2>/dev/null || true
  fi
  if [ -n "$network_pid" ]; then
    # The setup shell is PID 1 in pasta's namespace and ignores SIGTERM.
    kill -KILL -- "-$network_pid" 2>/dev/null || true
    wait "$network_pid" 2>/dev/null || true
  fi
  [ -z "$network_dir" ] || rm -rf -- "$network_dir"
  if [ -n "$auth_bootstrap_dir" ]; then
    for f in "$auth_bootstrap_dir"/codex-auth.json "$auth_bootstrap_dir"/claude-credentials.json "$auth_bootstrap_dir"/copilot-github-token; do
      if [ -f "$f" ]; then
        shred -u -- "$f" 2>/dev/null || rm -f -- "$f"
      fi
    done
    rm -rf -- "$auth_bootstrap_dir"
  fi
  if [ "$agent_locked" -eq 1 ]; then
    rm -f -- "$instance_dir/system.qcow2" "$instance_dir/gcroot" "$instance_dir/.data.tmp"
  fi
  [ -z "$tmp_raw" ] || rm -f -- "$tmp_raw"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [ "$backend" = remote ]; then
  if ! curl --silent --fail --max-time 3 "http://127.0.0.1:${upstream_port}/health" >/dev/null; then
    cat >&2 <<EOF
No inference server responded on http://127.0.0.1:${upstream_port}/health.
On Nocturn, verify: systemctl status llama-cpp
From a laptop, open an SSH tunnel first:
  ssh -N -L 127.0.0.1:${upstream_port}:127.0.0.1:${upstream_port} nocturn
EOF
    exit 1
  fi
fi

layout=$(dotflake-agent paths --project "$project" --instance "$instance")
instance_dir=$(jq -r .directory <<<"$layout")
instance_lock=$(jq -r .lock <<<"$layout")
exec 9>"$instance_lock"
if ! flock -n 9; then
  echo "Instance is already running: $instance" >&2
  exit 1
fi
agent_locked=1
disk_image="$instance_dir/system.qcow2"
export AGENT_INBOX AGENT_OUTBOX AGENT_DATA_IMAGE
AGENT_INBOX=$(jq -r .inbox <<<"$layout")
AGENT_OUTBOX=$(jq -r .outbox <<<"$layout")
AGENT_DATA_IMAGE="$instance_dir/data.qcow2"
# discard can win between resolving paths and taking the permanent lock.
mkdir -p -- "$AGENT_INBOX" "$AGENT_OUTBOX"
# Legacy instances belong to the cloud launcher and may contain credentials.
# Keep local/remote instances separate even when the caller explicitly picks a name.
previous_backend=$backend
if [ -f "$instance_dir/backend" ]; then
  previous_backend=$(cat "$instance_dir/backend")
elif [ -f "$AGENT_DATA_IMAGE" ]; then
  previous_backend=cloud
fi
if [ "$previous_backend" != "$backend" ]; then
  echo "Instance '$instance' belongs to the $previous_backend backend; choose another --instance" >&2
  exit 2
fi
printf '%s\n' "$backend" >"$instance_dir/backend"
rm -f -- "$instance_dir/gcroot" "$disk_image" "$instance_dir/.data.tmp"
rm -rf -- "$instance_dir/auth-bootstrap"
# Send the current branch on every launch; the guest fetches it at boot.
if ! dotflake-agent push --project "$project" --instance "$instance"; then
  [ -f "$AGENT_INBOX/host.bundle" ] || exit 1
  echo "Note: the guest keeps the previously sent branch" >&2
fi
vm_store="@vmRunner@"
nix-store --realise "${vm_store%/bin/*}" --add-root "$instance_dir/gcroot" --indirect >/dev/null
if [ ! -f "$AGENT_DATA_IMAGE" ]; then
  tmp_raw=$(@mktemp@ -p "$instance_dir" .data.XXXXXX.raw)
  @qemuImg@ create -f raw "$tmp_raw" 32G
  @mkfsExt4@ -L agent-data "$tmp_raw" >/dev/null
  @qemuImg@ convert -f raw -O qcow2 "$tmp_raw" "$instance_dir/.data.tmp"
  mv -- "$instance_dir/.data.tmp" "$AGENT_DATA_IMAGE"
  rm -f -- "$tmp_raw"
  tmp_raw=""
fi

auth_bootstrap_dir="$instance_dir/auth-bootstrap"
mkdir -m 700 -- "$auth_bootstrap_dir"
if [ "$auth_replace" -eq 1 ]; then
  touch "$auth_bootstrap_dir/replace-auth"
fi
for provider in "${!auth[@]}"; do
  file=${auth[$provider]}
  case "$provider" in
  codex) target=codex-auth.json ;;
  claude) target=claude-credentials.json ;;
  copilot)
    if [ -n "$file" ]; then
      copilot_token=$(cat <"$file")
    elif [ -n "${COPILOT_GITHUB_TOKEN:-}" ]; then
      copilot_token=$COPILOT_GITHUB_TOKEN
    else
      copilot_token=$(@secretTool@ lookup service copilot-cli 2>/dev/null || true)
    fi
    copilot_token="${copilot_token//[[:space:]]/}"
    if [ -n "$copilot_token" ]; then
      printf '%s\n' "$copilot_token" >"$auth_bootstrap_dir/copilot-github-token"
    else
      echo "Note: no Copilot CLI token found, Copilot in the VM will not be logged in (see --auth in --help)" >&2
    fi
    unset copilot_token
    continue
    ;;
  esac
  if [[ -r $file && ! -d $file ]]; then
    cat <"$file" >"$auth_bootstrap_dir/$target"
  else
    echo "Note: no $provider credentials found (see --auth in --help)" >&2
  fi
done
if [ -n "$guest_exec" ]; then
  # Line 1: host terminal rows and columns, line 2: TERM, rest: the command.
  {
    stty size 2>/dev/null </dev/tty || echo
    printf '%s\n' "${TERM:-}"
    printf '%s\n' "$guest_exec"
  } >"$auth_bootstrap_dir/exec-command"
fi

if [ "$backend" = remote ]; then
  # Guest CIDs are host-wide; hold a lock on ours while the VM runs.
  cid_lock_dir="${XDG_RUNTIME_DIR:-/tmp}/dotflake-vsock-cids"
  mkdir -p -- "$cid_lock_dir"
  chmod 700 -- "$cid_lock_dir"
  for candidate in $(seq 100 250); do
    exec 8>"$cid_lock_dir/$candidate.lock"
    if flock -n 8; then
      guest_cid=$candidate
      break
    fi
    exec 8>&-
  done
  if [ -z "$guest_cid" ]; then
    echo "No free guest vsock CID available in 100..250" >&2
    exit 1
  fi
  # The CID lock keeps this port unique among running launchers; max-children
  # caps the host processes a guest can make the relay fork.
  vsock_port=$((20000 + guest_cid))
  socat VSOCK-LISTEN:"$vsock_port",fork,max-children=16 TCP4:127.0.0.1:"$upstream_port" 8>&- 9>&- </dev/null &
  relay_pid=$!
  printf '%s\n' "$vsock_port" >"$auth_bootstrap_dir/inference-vsock-port"
fi

if [ "$network" = online ]; then
  # passt hands these resolvers to the guest, and the namespace allows only DNS
  # to them. Loopback stubs and link-local resolvers are unreachable there, so
  # prefer systemd-resolved's upstream list and skip them.
  resolv=/etc/resolv.conf
  [ ! -r /run/systemd/resolve/resolv.conf ] || resolv=/run/systemd/resolve/resolv.conf
  dns_servers=()
  while read -r key server _; do
    case "$key:$server" in
    nameserver:127.* | nameserver:::1 | nameserver:fe80:* | nameserver:*%*) ;;
    nameserver:?*) dns_servers+=("$server") ;;
    esac
  done <"$resolv"
  if [ "${#dns_servers[@]}" -eq 0 ]; then
    echo "No usable DNS server in $resolv; the filtered VM network needs a non-loopback resolver" >&2
    exit 1
  fi

  # Block private and special ranges, plus the host's own addresses and directly
  # connected networks, which can be public (especially with IPv6). `ip rule add`
  # rejects duplicates, so normalize and deduplicate.
  mapfile -t blocked < <(
    {
      printf '"%s"\n' 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 \
        172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4 ::1/128 fc00::/7 fe80::/10 ff00::/8
      ip -j address show | jq '.[].addr_info[].local'
      for family in -4 -6; do
        ip -j "$family" route show | jq '.[] | select(.gateway == null and .dst != "default") | .dst'
      done
    } | jq -r 'if test("/") then . elif test(":") then . + "/128" else . + "/32" end' | sort -u
  )

  network_dir=$(@mktemp@ -d "${XDG_RUNTIME_DIR:-/tmp}/df-net.XXXXXX")
  export AGENT_NET_SOCKET="$network_dir/net.sock"
  # A separate process group lets cleanup stop both pasta and passt. Close the
  # instance lock before creating any network children, including on failure.
  # Expand the script in the namespace, not in the launcher.
  # shellcheck disable=SC2016
  setsid pasta --config-net -t none -u none -T none -U none --no-map-gw -q -- \
    bash -euo pipefail -c '
    socket=$1 dns_count=$2
    shift 2
    dns_options=()
    for server in "${@:1:dns_count}"; do
      family=-4
      [[ $server != *:* ]] || family=-6
      for protocol in tcp udp; do
        ip "$family" rule add pref 100 to "$server" ipproto "$protocol" dport 53 lookup main
      done
      dns_options+=(-D "$server")
    done
    for net in "${@:dns_count+1}"; do
      family=-4
      [[ $net != *:* ]] || family=-6
      ip "$family" rule add pref 200 prohibit to "$net"
    done
    exec passt -f -q -t none -u none --no-map-gw -s "$socket" "${dns_options[@]}"
  ' dotflake-vm-network "$AGENT_NET_SOCKET" "${#dns_servers[@]}" "${dns_servers[@]}" \
    "${blocked[@]}" 8>&- 9>&- </dev/null &
  network_pid=$!
  for _ in {1..100}; do
    if [ -S "$AGENT_NET_SOCKET" ] || ! kill -0 "$network_pid" 2>/dev/null; then
      break
    fi
    sleep 0.1
  done
  if [ ! -S "$AGENT_NET_SOCKET" ]; then
    echo "Filtered VM network did not start (pasta, routing rules or passt)" >&2
    exit 1
  fi
fi

export AUTH_VM_BOOTSTRAP_DIR="$auth_bootstrap_dir"
export NIX_DISK_IMAGE="$disk_image"
export QEMU_OPTS="-m $ram_mb -smp $cpus"
if [ "$network" = offline ]; then
  QEMU_OPTS+=" -nic none"
else
  # QEMU_OPTS is split into arguments by the generated NixOS runner.
  if [[ $AGENT_NET_SOCKET == *[[:space:],]* ]]; then
    echo "The network socket path must not contain whitespace or commas" >&2
    exit 2
  fi
  QEMU_OPTS+=" -net nic,netdev=agent,model=virtio -netdev stream,id=agent,addr.type=unix,addr.path=$AGENT_NET_SOCKET"
fi
if [ "$backend" = remote ]; then
  QEMU_OPTS+=" -device vhost-vsock-pci,guest-cid=$guest_cid"
fi
# Keep instance/CID lock FDs inherited by QEMU so locks stay held if the launcher exits unexpectedly.
"@vmRunner@" <&0 &
runner_pid=$!
wait "$runner_pid"
