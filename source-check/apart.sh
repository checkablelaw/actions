#!/bin/bash
# apart.sh <program> [<argument>...]: runs a reader's program without network, without rights, with nothing to write
# but an empty /tmp of its own, and ends everything it started when it stops.
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
# A user of its own each time, because the kernel keeps keys for a user after the program stops.
user=$((100000 + $(od -An -N3 -tu4 /dev/urandom)))
# Each place by itself: `ro=recursive` of Ubuntu's mount says that it worked, and leaves /run and /dev/shm open.
# shellcheck disable=SC2016
exec sudo -n unshare --mount --net --pid --ipc --fork --kill-child --mount-proc -- /bin/sh -c '
  while read -r _ _ _ _ place _; do
    case $place in /proc/?*) continue ;; esac
    mount -o remount,bind,ro "$place" || exit 1
  done < /proc/self/mountinfo
  for place in /home /root /run /dev/shm; do
    mount -t tmpfs -o ro,size=1m,nosuid,nodev tmpfs "$place" || exit 1
  done
  mount -t tmpfs -o size=1g,nosuid,nodev tmpfs /tmp || exit 1
  user=$1; shift
  exec setpriv --reuid="$user" --regid="$user" --clear-groups --no-new-privs --inh-caps=-all \
    env -i PATH=/usr/bin:/bin HOME=/tmp LANG=C.UTF-8 "$@"
' sh "$user" "$@"
