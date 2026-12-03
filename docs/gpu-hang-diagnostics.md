# GPU Hang Diagnostics

Graphical hosts automatically save i915 hang diagnostics in unique UTC-stamped
directories under `/var/log/gpu-hang/`. Use `sudo` to read the captures, which
contain GPU memory and journal data.

## Capture before rebooting

Run a manual capture while the i915 error state is still available.

```bash
sudo gpu-hang-capture --once
```

The command prints the capture directory and exits nonzero if the capture is
incomplete. Check the saved files before rebooting. Rebooting clears the sysfs
dump, and captures saved under `/var/log/gpu-hang/` persist.

## Review the previous boot

After recovery, run `gnome-freeze-debug -1` for the previous boot's journal
and GNOME crash diagnostics.
