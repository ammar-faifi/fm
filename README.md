# fm

Fast mount for removable storage on Linux. One Bash script around `lsblk`,
`udisksctl`, `mount` and `umount`.

![Recording](./output.gif)


```
fm                 browse removable storage interactively
fm list            just print it (also what plain fm does in a pipe or script)
fm mount           mount the stick you just plugged in (asks if there are several)
fm mount BACKUP    by label, UUID or device (sdb1, /dev/sdb1, or sdb for the whole disk)
fm umount          unmount it
fm eject           unmount every partition and power the drive off
cd "$(fm m)"       stdout is only the mount path
```

Short forms: `m`, `u`, `e`, `ls`. See `fm --help` for options.

## Interactive view

Disks show their vendor and model, partitions their label.

| Key | Action |
|---|---|
| `j` / `k`, or arrows | move down / up |
| `m` | mount the selected device |
| `u` | unmount it |
| `e` | eject: unmount the whole drive it is on and power it off |
| `c` | go there: mount if needed, quit, and `cd` to it |
| `q` | quit |

On a whole disk, `m` and `u` act on all of its partitions. Drives appear and
disappear by themselves as you plug and unplug them.

For `c` to change your shell's directory, add this to `~/.bashrc` or `~/.zshrc`:

```
eval "$(fm init)"
```

Without it, `c` quits and prints the `cd` command instead.

## Install

```
sudo install -m 755 fm /usr/local/bin/fm
```

Needs Bash 4.4+, util-linux and coreutils. `udisksctl` (package `udisks2`) is optional.

## Without udisksctl

If `udisksctl` is missing, or its daemon is unreachable, fm does the same job itself:

- mounts at `/run/media/USER/LABEL` (or the UUID, or the device name), adding a
  number if the name is taken, and removes the directory on unmount
- uses `nosuid,nodev`, and makes FAT, exFAT and NTFS files belong to you
- detaches the drive through `/sys/block/DISK/device/delete` on eject
- calls `sudo` (or `doas`) for the steps that need root

`--native` selects this mode explicitly.

## Limits

- Disks holding the running system are never offered, unmounted or ejected.
  Other internal disks need `--force`.
- Encrypted (LUKS) drives must be unlocked first; fm then mounts them, but
  you must lock them again before `fm eject`.
- As with udisks, ext4 and similar filesystems keep the ownership stored on them.

## Tests

`tests/run.sh` runs fm against stub commands; it needs no root and touches no devices.
The tests of the interactive view need `python3`.

## License

fm is free software under the [GNU Affero General Public License v3.0 or later](LICENSE)
(SPDX: `AGPL-3.0-or-later`).
