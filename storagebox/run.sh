#!/bin/sh
# Mounts the Storage Box with SMB 3.1.1 encryption and re-exports it on 127.0.0.2.
set -eu
umask 077

OPTIONS=/data/options.json
RUN=/tmp/sb
BOX=/mnt/box
SMBD_PID=

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }
die() { log "ERROR: $*"; exit 1; }

# Run in the background and wait, so that SIGTERM is handled immediately.
nap() { sleep "$1" & wait $!; }

mounted() { grep -q " $BOX cifs " /proc/mounts; }

# Disconnect SMB clients so they cannot keep using a detached file system.
drop_clients() { smbcontrol smbd close-share storagebox >/dev/null 2>&1 || true; }

unmount_box() {
  if mounted; then
    timeout 10 umount "$BOX" 2>/dev/null || umount -l "$BOX" || log "WARNING: unmount failed"
  fi
}

stop() {
  log "Stopping"
  [ -z "$SMBD_PID" ] || kill "$SMBD_PID" 2>/dev/null || true
  unmount_box
  exit 0
}
trap stop TERM INT

# Validate again here: the Supervisor schema does not reject newlines in passwords,
# which would add lines to the credentials file.
[ -r "$OPTIONS" ] || die "$OPTIONS is missing"
problem=$(jq -r '
  def text(k): .[k] | type == "string" and length > 0 and (test("[\u0000-\u001f\u007f]") | not);
  def name(k; re): .[k] == null or .[k] == "" or (.[k] | type == "string" and (test("[\u0000-\u001f]") | not) and test(re));
  [ (if text("username") and name("username"; "^[A-Za-z0-9][A-Za-z0-9._-]*$") then empty else "username" end),
    (if text("password") then empty else "password" end),
    (if text("smb_password") and (.smb_password | length >= 8) then empty else "smb_password (8 characters or more)" end),
    (if name("server"; "^[A-Za-z0-9][A-Za-z0-9.-]*$") then empty else "server" end),
    (if name("share"; "^[A-Za-z0-9][A-Za-z0-9._-]*$") then empty else "share" end)
  ] | join(", ")' "$OPTIONS") || die "Cannot parse $OPTIONS"
[ -z "$problem" ] || die "Missing or invalid option(s): $problem. Fix them in the add-on configuration."

username=$(jq -r .username "$OPTIONS")
server=$(jq -r '.server // ""' "$OPTIONS")
share=$(jq -r '.share // ""' "$OPTIONS")
[ -n "$server" ] || server="$username.your-storagebox.de"
if [ -z "$share" ]; then
  case $username in
    *-sub*) share=$username ;;
    *) share=backup ;;
  esac
fi

# Secrets go from the options file to tmpfs or a pipe, never into argv or the environment.
rm -rf "$RUN"
mkdir -p "$RUN/log" "$RUN/private" "$RUN/lock" "$RUN/state" "$RUN/cache" "$RUN/pid" "$RUN/ncalrpc"
jq -r '"username=\(.username)\npassword=\(.password)"' "$OPTIONS" >"$RUN/credentials"
jq -r '.smb_password, .smb_password' "$OPTIONS" | smbpasswd -s -a homeassistant >/dev/null \
  || die "Cannot create the local share user"
# smbd switches to the unprivileged user and must still be able to traverse to its directories.
chmod 711 "$RUN"

# No --no-process-group: smbd signals its whole group on exit, which would hit this script.
smbd --foreground --debug-stdout &
SMBD_PID=$!

hint() {
  case $1 in
    *"could not resolve"*) echo "Cannot resolve $server. Check internet and DNS." ;;
    *"error(13)"*) echo "Login refused. Check user name and password, and that SMB support is enabled for this account." ;;
    *"error(2)"*) echo "Share '$share' not found. A sub-account's share is its user name; the main account's is 'backup'." ;;
    *"error(95)"* | *"error(22)"*) echo "The server does not offer encrypted SMB 3.1.1. Refusing to connect without encryption." ;;
    *) echo "Cannot reach $server on port 445. Check internet, 'External Reachability' and SMB support in the Hetzner console, and that your router or provider does not block port 445." ;;
  esac
}

# Returns 0 only for a mount that is verifiably encrypted SMB 3.1.1.
mount_box() {
  timeout 90 mount -t cifs "//$server/$share" "$BOX" -o \
    "credentials=$RUN/credentials,vers=3.1.1,seal,soft,echo_interval=10,cache=none,nobrl,nosharesock,nosuid,nodev,noexec,uid=1000,forceuid,gid=1000,forcegid,file_mode=0660,dir_mode=0770" \
    >"$RUN/mount.log" 2>&1 &
  wait $! || return 1
  if ! grep " $BOX cifs " /proc/mounts | grep -q 'vers=3\.1\.1,.*,seal,'; then
    unmount_box
    echo "mount error(95): mounted without seal" >"$RUN/mount.log"
    return 1
  fi
}

delay=5
failures=0
full_warned=
log "Connecting to //$server/$share"
while :; do
  kill -0 "$SMBD_PID" 2>/dev/null \
    || die "Samba stopped. Is something else using port 445 on 127.0.0.2?"

  if ! mounted; then
    drop_clients
    if mount_box; then
      drop_clients
      log "Connected, encrypted (SMB 3.1.1 seal). Local share: //127.0.0.2/storagebox"
      delay=5
      failures=0
      continue
    fi
    output=$(cat "$RUN/mount.log")
    case $output in
      # Do not hammer the server with a wrong password.
      *"error(13)"*) delay=300 ;;
    esac
    log "ERROR: $(hint "$output") Retrying in ${delay}s. [$(echo "$output" | head -n 1)]"
    nap "$delay"
    delay=$((delay * 2))
    [ "$delay" -le 300 ] || delay=300
    continue
  fi

  # statfs always asks the server. "soft" bounds how long it can block.
  timeout 90 stat -f -c '%b %a' "$BOX" >"$RUN/statfs" 2>/dev/null &
  if wait $!; then
    failures=0
    read -r blocks available <"$RUN/statfs"
    if [ "$blocks" -gt 0 ] && [ $((available * 100 / blocks)) -eq 0 ]; then
      [ -n "$full_warned" ] || log "WARNING: the Storage Box is almost full. Writes will fail; delete files or upgrade the plan."
      full_warned=1
    else
      full_warned=
    fi
  else
    failures=$((failures + 1))
    log "WARNING: the Storage Box does not answer ($failures/3)"
    if [ "$failures" -ge 3 ]; then
      log "Reconnecting. Until then the share rejects access."
      umount -l "$BOX" || log "WARNING: unmount failed"
      drop_clients
      failures=0
      continue
    fi
  fi
  nap 30
done
