#!/bin/sh
# Mounts the Storage Box over SFTP (SSHFS, port 22) and re-exports it on 127.0.0.2.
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

mounted() { grep -q " $BOX fuse.sshfs " /proc/mounts; }
alive() { mounted && pgrep -x sshfs >/dev/null; }

# Disconnect SMB clients so they cannot keep using a detached file system.
drop_clients() { smbcontrol smbd close-share storagebox >/dev/null 2>&1 || true; }

unmount_box() {
  if mounted; then
    timeout 10 umount "$BOX" 2>/dev/null || umount -l "$BOX" || log "WARNING: unmount failed"
  fi
  # A detached mount can leave the process behind.
  pkill -x sshfs || true
}

stop() {
  log "Stopping"
  [ -z "$SMBD_PID" ] || kill "$SMBD_PID" 2>/dev/null || true
  unmount_box
  exit 0
}
trap stop TERM INT

# Validate again here: the Supervisor schema does not reject newlines in passwords,
# which would cut the password sent to the server.
[ -r "$OPTIONS" ] || die "$OPTIONS is missing"
problem=$(jq -r '
  def text(k): .[k] | type == "string" and length > 0 and (test("[\u0000-\u001f\u007f]") | not);
  def name(k; re): .[k] == null or .[k] == "" or (.[k] | type == "string" and (test("[\u0000-\u001f]") | not) and test(re));
  [ (if text("username") and name("username"; "^[A-Za-z0-9][A-Za-z0-9._-]*$") then empty else "username" end),
    (if text("password") then empty else "password" end),
    (if text("smb_password") and (.smb_password | length >= 8) then empty else "smb_password (8 characters or more)" end),
    (if name("server"; "^[A-Za-z0-9][A-Za-z0-9.-]*$") then empty else "server" end),
    (if name("host_key"; "^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/]+={0,3}$") then empty else "host_key" end)
  ] | join(", ")' "$OPTIONS") || die "Cannot parse $OPTIONS"
[ -z "$problem" ] || die "Missing or invalid option(s): $problem. Fix them in the add-on configuration."

username=$(jq -r .username "$OPTIONS")
server=$(jq -r '.server // ""' "$OPTIONS")
host_key=$(jq -r '.host_key // ""' "$OPTIONS")
[ -n "$server" ] || server="$username.your-storagebox.de"
# Hetzner's published port 22 host key, the same for every Storage Box.
[ -n "$host_key" ] || host_key="ssh-rsa AAAAB3NzaC1yc2EAAAABIwAAAQEA5EB5p/5Hp3hGW1oHok+PIOH9Pbn7cnUiGmUEBrCVjnAw+HrKyN8bYVV0dIGllswYXwkG/+bgiBlE6IVIBAq+JwVWu1Sss3KarHY3OvFJUXZoZyRRg/Gc/+LRCE7lyKpwWQ70dbelGRyyJFH36eNv6ySXoUYtGkwlU5IVaHPApOxe4LHPZa/qhSRbPo2hwoh0orCtgejRebNtW5nlx00DNFgsvn8Svz2cIYLxsPVzKgUxs8Zxsxgn+Q/UvR7uq4AbAhyBMLxv7DjJ1pc7PJocuTno2Rw9uMZi1gkjbnmiOh6TTXIEWbnroyIhwc8555uto9melEUmWNQ+C+PwAK+MPw=="
case $host_key in
  ssh-rsa\ *) algorithms=rsa-sha2-512 ;;
  *) algorithms=${host_key%% *} ;;
esac

# Secrets go from the options file to tmpfs or a pipe, never into argv or the environment.
rm -rf "$RUN"
mkdir -p "$RUN/log" "$RUN/private" "$RUN/lock" "$RUN/state" "$RUN/cache" "$RUN/pid" "$RUN/ncalrpc"
jq -r .password "$OPTIONS" >"$RUN/password"
printf '%s %s\n' "$server" "$host_key" >"$RUN/known_hosts"
jq -r '.smb_password, .smb_password' "$OPTIONS" | smbpasswd -s -a homeassistant >/dev/null \
  || die "Cannot create the local share user"
# smbd switches to the unprivileged user and must still be able to traverse to its directories.
chmod 711 "$RUN"

# No --no-process-group: smbd signals its whole group on exit, which would hit this script.
smbd --foreground --debug-stdout &
SMBD_PID=$!

hint() {
  case $1 in
    *"Could not resolve"*) echo "Cannot resolve $server. Check internet and DNS." ;;
    *"Permission denied"*) echo "Login refused. Check user name and password." ;;
    *"Host key verification failed"* | *"no matching host key"*) echo "The server's host key is not the expected one. Refusing to connect. See the documentation." ;;
    *) echo "Cannot connect to $server on port 22. Check internet and 'External Reachability' in the Hetzner console." ;;
  esac
}

# Exits 0 only once SSH has authenticated and the file system is mounted.
mount_box() {
  # sshfs discards ssh's messages when it daemonizes, so ssh logs them itself (-E).
  rm -f "$RUN/ssh.log"
  timeout 90 sshfs "$username@$server:" "$BOX" -F /dev/null -p 22 -o \
    "ssh_command=ssh -E $RUN/ssh.log,password_stdin,UserKnownHostsFile=$RUN/known_hosts,GlobalKnownHostsFile=/dev/null,StrictHostKeyChecking=yes,HostKeyAlgorithms=$algorithms,PreferredAuthentications=password,NumberOfPasswordPrompts=1,ConnectTimeout=20,ServerAliveInterval=15,ServerAliveCountMax=3,reconnect,dcache_timeout=10,allow_other,nosuid,nodev,noexec,uid=1000,gid=1000,umask=0007" \
    <"$RUN/password" >"$RUN/mount.log" 2>&1 &
  wait $! && mounted
}

delay=5
failures=0
full_warned=
log "Connecting to $username@$server"
while :; do
  kill -0 "$SMBD_PID" 2>/dev/null \
    || die "Samba stopped. Is something else using port 445 on 127.0.0.2?"

  if ! alive; then
    drop_clients
    unmount_box
    if mount_box; then
      drop_clients
      log "Connected over SSH (encrypted). Local share: //127.0.0.2/storagebox"
      delay=5
      failures=0
      continue
    fi
    output=$(cat "$RUN/ssh.log" "$RUN/mount.log" 2>/dev/null | grep -v "^Warning:" || true)
    case $output in
      # Do not hammer the server with a wrong password.
      *"Permission denied"*) delay=300 ;;
    esac
    log "ERROR: $(hint "$output") Retrying in ${delay}s. [$(echo "$output" | tr "\n" " " | cut -c1-200)]"
    nap "$delay"
    delay=$((delay * 2))
    [ "$delay" -le 300 ] || delay=300
    continue
  fi

  # statfs always asks the server. ServerAlive bounds how long it can block.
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
      unmount_box
      drop_clients
      failures=0
      continue
    fi
  fi
  nap 30
done
