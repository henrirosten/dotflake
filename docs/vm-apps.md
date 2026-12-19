# VM Apps

Each [managed host](../README.md#managed-hosts) has a QEMU app named `<host>-vm`.
Run the app from the dotflake checkout. Use `--help` to see the runner options.

```bash
nix run .#x1-vm -- --help
```

## Disks and resources

A VM disk image that a launch creates is deleted on exit by default. Use
`--keep-disk` to persist it; later launches reuse and keep an existing image.
Use `--disk-image` or `NIX_DISK_IMAGE` to override the default path
`./<vm-name>.qcow2`.

```bash
nix run .#x1-vm -- --ram-mb 2048 --cpus 2 --disk-size 16G --disk-image ./x1.qcow2 --keep-disk
```

## Host directory shares

QEMU exposes the host Nix store read-only over 9p. Use `--share-dir` for
additional directories. QEMU also enforces read-only access for these shares.

```bash
nix run .#generic-vm -- --share-dir /path/to/host/dir
nix run .#generic-vm -- --share-dir ~/src/dotflake --share-dir /path/to/fixtures
```

A single directory mounts at `/mnt/host-share`. Multiple directories mount
under `/mnt/host-share/<name>`. The guest shell opens in the user's home
directory and prints the mount paths. Shared paths must exclude colons, commas,
and whitespace.

## Graphical apps over SSH

The host VM apps forward guest SSH to `127.0.0.1:2222` on the host. Start the VM
and keep its disk across sessions.

```bash
nix run .#generic-vm -- --keep-disk
```

Connect with trusted X11 forwarding from a second terminal on a host with an X
server.

```bash
ssh -Y -p 2222 hrosten@127.0.0.1
```

Start Firefox from the SSH session.

```bash
firefox &
```

## VPN in a VM

Use the [VPN configuration and age key](../README.md#vpn) to prepare a dedicated
host directory containing `vpn.yaml` and `keys.txt`. Start the guest with that
directory mounted read-only.

```bash
nix run .#generic-vm -- --share-dir /path/to/vpn-vm-share
```

After boot, run `vpn list` or `vpn <profile>` in the guest.
