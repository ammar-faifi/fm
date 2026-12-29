#!/usr/bin/env bash
# Runs fm against stub system commands. Needs no root and touches no devices.
# run.sh runs every part in parallel; run.sh cli|ui1|ui2 runs one.
set -u
if [ $# = 0 ]; then
  pids=() rc=0
  for part in cli ui1 ui2; do "$BASH" "$0" $part & pids+=($!); done
  for p in "${pids[@]}"; do wait "$p" || rc=1; done
  exit $rc
fi
PART=$1
FM=$(cd "$(dirname "$0")/.." && pwd)/fm
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
export STATE=$W/state FM_SYSFS=$W/sys FM_MEDIA=$W/media FM_UDEV=$W/udev
mkdir -p "$W/bin" "$STATE"
unset SUDO_USER DOAS_USER
PASS=0 FAIL=0

stub() { cat > "$W/bin/$1"; chmod +x "$W/bin/$1"; }
# $STATE/devs holds lsblk -P lines without MOUNTPOINT; $STATE/mnt holds "dev<TAB>dir".
stub lsblk <<'S'
#!/usr/bin/env bash
while IFS= read -r l; do
  k=${l#*KNAME=\"}; k=${k%%\"*}
  m=$(awk -F'\t' -v d="$k" '$1==d{x=$2} END{print x}' "$STATE/mnt")
  printf '%s MOUNTPOINT="%s"\n' "$l" "$m"
done < "$STATE/devs" | if [ -e "$STATE/hide" ] && [ -z "${AS_ROOT:-}" ]; then
  sed -E 's/(FSTYPE|LABEL|UUID)="[^"]*"/\1=""/g'; else cat; fi
S
stub sudo <<'S'
#!/usr/bin/env bash
[ "$1" = -- ] && shift
echo "sudo $*" >> "$STATE/log"; AS_ROOT=1 exec "$@"
S
stub mount <<'S'
#!/usr/bin/env bash
echo "mount $*" >> "$STATE/log"
[ -e "$STATE/failmount" ] && exit 32
printf '%s\t%s\n' "$4" "$5" >> "$STATE/mnt"
S
stub umount <<'S'
#!/usr/bin/env bash
echo "umount $*" >> "$STATE/log"
[ -e "$STATE/busy" ] && exit 32
awk -F'\t' -v d="$2" '$2!=d' "$STATE/mnt" > "$STATE/m2"; mv "$STATE/m2" "$STATE/mnt"
S
stub udisksctl <<'S'
#!/usr/bin/env bash
echo "udisksctl $*" >> "$STATE/log"
case $1 in
  status) [ ! -e "$STATE/nodaemon" ] ;;
  mount) printf '%s\t/run/media/me/X\n' "$3" >> "$STATE/mnt"; echo "Mounted $3 at /run/media/me/X" ;;
  unmount) grep -v "^$3	" "$STATE/mnt" > "$STATE/m2"; mv "$STATE/m2" "$STATE/mnt" ;;
esac
S

dev() { # kname pkname type size rm hotplug tran fstype label uuid [name]
  printf 'NAME="%s" KNAME="%s" PKNAME="%s" TYPE="%s" SIZE="%s" RM="%s" HOTPLUG="%s" TRAN="%s" FSTYPE="%s" LABEL="%s" UUID="%s"\n' \
    "${11:-$1}" "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}" >> "$STATE/devs"
}
reset() {
  rm -rf "$STATE" "$FM_MEDIA" "$FM_SYSFS"; mkdir -p "$STATE"; : > "$STATE/mnt"; : > "$STATE/log"
  dev /dev/sda '' disk 1T 0 0 sata '' '' ''
  dev /dev/sda1 /dev/sda part 1T 0 0 '' ext4 root r-1
  dev /dev/sda2 /dev/sda part 9G 0 0 '' ext4 data d-1
  printf '/dev/sda1\t/\n' >> "$STATE/mnt"
}
stick()  { dev /dev/sdb '' disk 8G 1 1 usb '' '' ''; dev /dev/sdb1 /dev/sdb part 8G 1 1 '' vfat "${1-STICK}" AAAA-1; }
stick2() { dev /dev/sdc '' disk 4G 1 1 usb '' '' ''; dev /dev/sdc1 /dev/sdc part 4G 1 1 '' ext4 "${1-TWO}" BBBB-2; }

fm() { OUT=$(PATH="$W/bin:${ONLY:-$PATH}" "$BASH" "$FM" "$@" 2>"$STATE/err" </dev/null); RC=$?; ERR=$(cat "$STATE/err"); }
ok() { # ok DESCRIPTION CONDITION...
  local d=$1; shift
  if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $d"; echo "  rc=$RC out=$OUT"; echo "  err=$ERR"; sed 's/^/  log: /' "$STATE/log"; fi
}
eq() { [[ $1 == "$2" ]]; }
has() { [[ $1 == *"$2"* ]]; }
hasnt() { [[ $1 != *"$2"* ]]; }
log() { cat "$STATE/log"; }
ME=$(id -un)

if [ "$PART" = cli ]; then

reset; stick; fm
ok "list shows the stick" has "$OUT" /dev/sdb1
ok "list hides internal disks" hasnt "$OUT" /dev/sda
ok "columns fit their contents" has "$OUT" "/dev/sdb1  part  8G    vfat    STICK        -"
fm list -a; ok "list -a shows everything" has "$OUT" /dev/sda2
model() { # model KNAME VENDOR MODEL
  sed "s#^\\(.* KNAME=\"$1\".*\\)\$#\\1 VENDOR=\"$2\" MODEL=\"$3\"#" "$STATE/devs" > "$STATE/d2"; mv "$STATE/d2" "$STATE/devs"
}
reset; stick ''; stick2; model /dev/sdb 'KIOXIA  ' 'TransMemory     '; model /dev/sdc ATA 'Samsung SSD'; fm
ok "disk row shows vendor and model" has "$OUT" "-       KIOXIA TransMemory  -"
ok "ATA is not a vendor" test "${OUT/ATA/}" = "$OUT" -a "${OUT/Samsung SSD/}" != "$OUT"
fm mount; ok "picker names the drive of unlabelled partitions" has "$ERR" "/dev/sdb1  8G  vfat  (KIOXIA TransMemory)"
reset; stick; model /dev/sdb Acme 'ACME Stick'; fm; ok "vendor is not repeated" hasnt "$OUT" "Acme"
reset; stick; model /dev/sdb 0x1af4 ''; fm; ok "raw vendor IDs are hidden" hasnt "$OUT" 0x
reset; fm mount; ok "nothing to mount fails" eq $RC 1

reset; stick; fm mount
ok "udisks mount prints only the path" eq "$RC:$OUT" "0:/run/media/me/X"
ok "udisks mount uses no sudo" hasnt "$(log)" sudo
fm mount sdb1; ok "mounting twice is idempotent" eq "$RC:$OUT" "0:/run/media/me/X"
fm u; ok "udisks unmount" has "$(log)" "udisksctl unmount -b /dev/sdb1"
fm m -r -o noexec STICK; ok "options reach udisksctl" has "$(log)" "mount -b /dev/sdb1 -o ro,noexec"
fm eject sdb1
ok "eject unmounts first" eq "$(grep -v status "$STATE/log" | tail -2)" $'udisksctl unmount -b /dev/sdb1\nudisksctl power-off -b /dev/sdb'

D=$FM_MEDIA/$ME
reset; stick; fm --native mount
ok "native mounts under media/user/label" eq "$RC:$OUT" "0:$D/STICK"
ok "native vfat is owned by the user" has "$(log)" "uid=$(id -u),gid=$(id -g)"
ok "native is nosuid,nodev" has "$(log)" nosuid,nodev
ok "native avoids udisksctl" hasnt "$(log)" udisksctl
fm --native umount "$D/STICK"
ok "native unmount removes the directory" test $RC = 0 -a ! -e "$D/STICK"
fm --native mount; fm umount
ok "udisks unmount cleans up a native mount" test $RC = 0 -a ! -e "$D/STICK"
mkdir -p "$D/STICK/x"; fm --native mount
ok "name collision gets a suffix" eq "$OUT" "$D/STICK1"
ok "existing directory is kept" test -d "$D/STICK/x"

reset; stick; touch "$STATE/failmount"; fm --native mount
ok "failed mount cleans up" test $RC = 1 -a ! -e "$D/STICK"
reset; stick; touch "$STATE/nodaemon"; fm mount
ok "dead daemon falls back" eq "$RC:$OUT" "0:$D/STICK"
mkdir "$W/tools"            # a PATH without the real udisksctl
for t in env bash awk sed grep id readlink tail cat mv mkdir rmdir chown; do ln -s "$(command -v $t)" "$W/tools/$t"; done
mv "$W/bin/udisksctl" "$W/u"; reset; stick; ONLY=$W/tools; fm mount; ONLY=
ok "missing udisksctl falls back" eq "$RC:$OUT" "0:$D/STICK"
mv "$W/u" "$W/bin/udisksctl"

reset; stick; mkdir -p "$FM_SYSFS/block/sdb/device"; : > "$FM_SYSFS/block/sdb/device/delete"
fm --native mount; fm --native eject
ok "native eject detaches the disk" eq "$RC:$(cat "$FM_SYSFS/block/sdb/device/delete")" 0:1
reset; stick; fm --native mount; touch "$STATE/busy"; fm --native eject
ok "busy eject fails and does not power off" eq "$RC$(log | grep -c tee)" 10

reset; stick; stick2; fm mount
ok "several candidates need a choice" test $RC = 1 -a "$(wc -l < "$STATE/mnt")" -eq 1
fm mount -a; ok "mount --all" eq "$RC:$(wc -l < "$STATE/mnt" | tr -d ' ')" 0:3
reset; stick SAME; stick2 SAME; fm mount SAME; ok "ambiguous label refused" has "$ERR" ambiguous

reset; fm mount sda2; ok "internal mount needs --force" eq $RC 1
fm mount -f sda2; ok "--force mounts internal" eq $RC 0
fm umount -f /; ok "never unmounts /" has "$ERR" refusing
fm eject -f sda; ok "never ejects the system disk" has "$ERR" refusing

reset; stick; printf '/dev/sdb1\t/var/mnt/usb\n' >> "$STATE/mnt"
fm umount; ok "stick on /var/mnt is not a system disk" eq $RC 0

# Running from a USB disk with an encrypted root: that disk must not be offered.
reset; dev /dev/sdd '' disk 9G 1 1 usb '' '' ''
dev /dev/sdd1 /dev/sdd part 9G 1 1 '' crypto_LUKS '' L1
dev /dev/dm-0 /dev/sdd1 crypt 9G 0 0 '' ext4 live L2 /dev/mapper/live
printf '/dev/dm-0\t/home\n' >> "$STATE/mnt"
fm; ok "system USB disk is not removable" eq "$OUT" ""

reset; dev /dev/sdd '' disk 9G 1 1 usb '' '' ''; dev /dev/sdd1 /dev/sdd part 9G 1 1 '' crypto_LUKS '' L1
fm mount sdd1; ok "LUKS explains itself" has "$ERR" unlock
dev /dev/dm-0 /dev/sdd1 crypt 9G 0 0 '' ext4 secret L2 /dev/mapper/secret
fm mount; ok "unlocked LUKS mounts" eq $RC 0
fm eject; ok "eject refuses while LUKS is open" test $RC = 1 -a "$(log | grep -c power-off)" = 0

# lsblk that hides filesystems from normal users
if [ "$(id -u)" != 0 ]; then
  reset; stick; touch "$STATE/hide"; fm --native mount
  ok "probes as root when nothing is visible" eq "$RC:$OUT" "0:$D/STICK"
  reset; stick; touch "$STATE/hide"; fm; ok "list never asks for root" hasnt "$(log)" sudo
fi
reset; stick; touch "$STATE/hide"; mkdir -p "$FM_UDEV/data"
sed 's/^\(.*KNAME="\/dev\/sdb1".*\)$/\1 MAJ:MIN="  8:17 "/' "$STATE/devs" > "$STATE/d2"; mv "$STATE/d2" "$STATE/devs"
printf 'E:ID_FS_TYPE=vfat\nE:ID_FS_LABEL=My_Stick\nE:ID_FS_LABEL_ENC=My\\x20Stick\n' > "$FM_UDEV/data/b8:17"
fm mount "My Stick"
ok "labels come from udev without root" test $RC = 0 -a "$(log | grep -c sudo)" = 0
rm -rf "$FM_UDEV"

# Hostile labels
reset; stick '\x24(touch\x20'"$W"'/pwn)\x60id\x60'; fm --native mount
ok "label is not executed" test $RC = 0 -a ! -e "$W/pwn"
reset; stick '../../evil'; fm --native mount; ok "label cannot escape" eq "$OUT" "$D/.._.._evil"
reset; stick '..'; fm --native mount; ok "dot-dot label" eq "$OUT" "$D/_"
reset; stick 'My\x20\x1b[31mDisk'; fm --native mount; ok "control characters stripped" eq "$OUT" "$D/My _[31mDisk"
reset; stick ''; fm --native mount; ok "no label uses the UUID" eq "$OUT" "$D/AAAA-1"

fm bogus; ok "unknown command" eq $RC 1
fm mount nosuch; ok "unknown target" has "$ERR" "no such"

# Interactive view: plain fm on a terminal
elif ! command -v python3 >/dev/null; then
  echo "$PART: skipped, needs python3"; exit 0
else
  T=$(dirname "$FM")/tests/on_tty.py
  ui() { OUT=$(PATH="$W/bin:$PATH" python3 "$T" "$1" "$BASH" "$FM" "${@:2}" 2>"$STATE/err"); RC=$?; ERR=''; LAST=${OUT##*$'\e[H'}; }
  mnts() { cut -f1 "$STATE/mnt" | tail -n +2 | tr '\n' ' '; }
  if [ "$PART" = ui1 ]; then
  reset; stick; stick2; ui q
  ok "q quits and restores the screen" test $RC = 0 -a "${OUT%$'\e[?1049l'*}" != "$OUT"
  ok "starts on the first device" has "$OUT" "> /dev/sdb "
  TTY_ROWS=0 ui '~q'
  ok "unknown terminal size still shows every row" has "$LAST" /dev/sdc1
  ui jmq;  ok "j then m mounts the second row" eq "$RC:$(mnts)" "0:/dev/sdb1 "
  ok "shows what happened" has "$LAST" "mounted /dev/sdb1"
  ui juq;  ok "u unmounts" eq "$RC:$(mnts)" "0:"
  ui juq;  ok "an error is shown, not fatal" test $RC = 0 -a "${LAST/not mounted/}" != "$LAST"
  ui jjjkmq; ok "k moves up" eq "$(mnts)" "/dev/sdc1 "
  reset; stick; stick2; ui $'kjjjjjjmq'; ok "stops at both ends" eq "$(mnts)" "/dev/sdc1 "
  reset; stick; stick2; ui $'\e[B\e[B\e[B\e[Amq'; ok "arrow keys" eq "$(mnts)" "/dev/sdc1 "
  else
  reset; stick; ui mq;     ok "m on a disk mounts its partitions" eq "$(mnts)" "/dev/sdb1 "
  reset; stick; stick2; ui jmeq
  ok "e on a partition unmounts and ejects its drive" eq "$RC:$(mnts):$(log | grep -c 'power-off -b /dev/sdb$')" "0::1"
  ok "e leaves other drives alone" hasnt "$(log)" "power-off -b /dev/sdc"
  reset; ui eq -a -f;      ok "e refuses the system disk" test "${LAST/refusing/}" != "$LAST" -a "$(log | grep -c power-off)" = 0
  # c: go to the mount point, through the shell function from `fm init`
  ln -s "$FM" "$W/bin/fm"
  go() { # go KEYS SHELL...
    OUT=$(cd / && PATH="$W/bin:$PATH" python3 "$T" "$1" "${@:2}" -c 'eval "$(fm init)"; fm --native; echo "rc=$? pwd=$PWD="' 2>&1); RC=$?; ERR=''; LAST=${OUT##*$'\e[H'}
  }
  D=$FM_MEDIA/$ME
  reset; stick 'My\x20$tick'; stick2; go jc "$BASH" --norc
  ok "c mounts and changes directory (bash)" has "$OUT" "rc=0 pwd=$D/My \$tick="
  go jc "$BASH" --norc; ok "c on a mounted device" has "$OUT" "pwd=$D/My \$tick="
  go jjc "$BASH" --norc; ok "c on a disk with one partition" has "$OUT" "pwd=$D/TWO="
  go gq "$BASH" --norc; ok "q stays put, g does nothing" has "$OUT" "rc=0 pwd=/="
  if command -v zsh >/dev/null; then
    go jc zsh -f; ok "c changes directory (zsh)" has "$OUT" "rc=0 pwd=$D/My \$tick="
  fi
  ui jc --native; ok "without fm init, c prints the command" test $RC = 0 -a "${LAST/cd *My/}" != "$LAST" -a "${LAST/fm init/}" != "$LAST"
  reset; stick; dev /dev/sdb2 /dev/sdb part 1G 1 1 '' ext4 B B-2; go cq "$BASH" --norc
  ok "c on a disk with several partitions asks to pick" test "${OUT/several partitions/}" != "$OUT" -a "${OUT%pwd=/=*}" != "$OUT"
  reset; stick; touch "$STATE/failmount"; go jcq "$BASH" --norc
  ok "c stays open when mounting fails" test "${OUT/could not mount/}" != "$OUT" -a "${OUT%pwd=/=*}" != "$OUT"
  reset; ui jkcmueq;         ok "empty list is harmless" test $RC = 0 -a "${OUT/No removable/}" != "$OUT"
  reset; ui $'\x03';      ok "Ctrl-C restores the screen" test $RC = 130 -a "${OUT%$'\e[?1049l'*}" != "$OUT"
  reset; (sleep 1; stick) & ui '~q'; wait; ok "new drives appear by themselves" has "$LAST" /dev/sdb1
  reset; stick; ui q list; ok "fm list stays non-interactive" hasnt "$OUT" $'\e['
  fi
fi

echo "$PART: $PASS passed, $FAIL failed"
(( FAIL == 0 ))
