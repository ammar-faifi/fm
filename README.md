# fm

Fast mount for removable storage on Linux. One Bash script around `lsblk`,
`udisksctl`, `mount` and `umount`.

```
fm                 list removable storage
fm mount           mount the stick you just plugged in (asks if there are several)
fm mount BACKUP    by label, UUID or device (sdb1, /dev/sdb1, or sdb for the whole disk)
fm umount          unmount it
fm eject           unmount every partition and power the drive off
cd "$(fm m)"       stdout is only the mount path
```

Short forms: `m`, `u`, `e`, `ls`. See `fm --help` for options.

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
