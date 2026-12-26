#!/usr/bin/env bash
# End-to-end test. Run as root on a disposable Linux host with Docker, AppArmor and the
# cifs and fuse modules, mount.cifs, jq and ss (CI runner or VM, never a Home Assistant system):
#   sudo tests/integration.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Awkward on purpose: every character here must survive the trip and never be logged.
# shellcheck disable=SC2016,SC2089,SC2090
REMOTE_PASS='r3mote,pa$s "w'\''d =#%\x'
# shellcheck disable=SC2016,SC2089
LOCAL_PASS='l0cal,pa$s "w'\''d =#%\x'
NET=sbtest
WORK=$(mktemp -d)
HOST_MNT=$WORK/mnt
# shellcheck disable=SC2090
export REMOTE_PASS LOCAL_PASS

step() { printf '\n== %s\n' "$*"; }
fail() {
  echo "FAIL: $*" >&2
  docker logs sb-addon 2>&1 | tail -n 30 >&2 || true
  exit 1
}
cleanup() {
  umount -l "$HOST_MNT" 2>/dev/null || true
  docker rm -f sb-addon sb-server sb-dump >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

wait_for() { # seconds, description, command...
  local n=$1 what=$2
  shift 2
  until "$@" >/dev/null 2>&1; do
    n=$((n - 1))
    [ "$n" -gt 0 ] || fail "timeout waiting for $what"
    sleep 1
  done
}
addon_log() { docker logs sb-addon 2>&1; }
log_has() { addon_log | grep "$1" >/dev/null; }
box_mounted() { docker exec sb-addon grep -q ' /mnt/box fuse.sshfs ' /proc/mounts; }

host_mount() { # exactly the options Supervisor's CIFSMount builds
  mount -t cifs //127.0.0.2/storagebox "$HOST_MNT" \
    -o "noserverino,soft,echo_interval=10,retrans=0,credentials=$WORK/hostcred"
}

start_server() {
  docker rm -f sb-server >/dev/null 2>&1 || true
  PASS=$REMOTE_PASS docker run -d --name sb-server --network "$NET" --ip 172.31.250.2 \
    -e PASS --tmpfs /data:size=40m sb-server-img >/dev/null
  wait_for 30 "test server" bash -c "</dev/tcp/172.31.250.2/22"
  HOST_KEY=$(docker exec sb-server cut -d' ' -f1,2 /etc/ssh/ssh_host_rsa_key.pub)
}

write_options() { # remote password, [jq filter]
  REMOTE=$1 HOST_KEY=$HOST_KEY jq -n '{username: "u1-sub1", password: env.REMOTE, smb_password: env.LOCAL_PASS,
    server: "172.31.250.2", host_key: env.HOST_KEY} | '"${2:-.}" >"$WORK/data/options.json"
}

start_addon() {
  docker rm -f sb-addon >/dev/null 2>&1 || true
  docker run -d --name sb-addon --init --network host \
    --cap-add SYS_ADMIN --device /dev/fuse \
    --security-opt apparmor=storagebox --tmpfs /tmp \
    -v "$WORK/data:/data:ro" sb-addon-img >/dev/null
}

step "Setup"
modprobe cifs
modprobe fuse
HOST_KEY=
# Only denials logged after this marker count.
MARKER="sbtest-$$-$(date +%s)"
echo "$MARKER" >/dev/kmsg
apparmor_parser -r storagebox/apparmor.txt
# CI publishes exactly this image, so it carries the real version label.
version=$(sed -n 's/^version: "\(.*\)"$/\1/p' storagebox/config.yaml)
docker build -q -t sb-addon-img --build-arg BUILD_VERSION="$version" storagebox >/dev/null
docker build -q -t sb-server-img -f tests/server.Dockerfile tests >/dev/null
docker network create --subnet 172.31.250.0/24 "$NET" >/dev/null
mkdir -p "$WORK/data" "$HOST_MNT"
printf 'username=homeassistant\npassword=%s\n' "$LOCAL_PASS" >"$WORK/hostcred"

step "Invalid options are rejected"
for filter in '.password = "a\nusername=evil"' '.server = "-oProxyCommand=x"' '.host_key = "ssh-rsa AAAA\nevil"' \
  '.username = "u1\nx"' '.smb_password = "short"'; do
  write_options "$REMOTE_PASS" "$filter"
  start_addon
  [ "$(docker wait sb-addon)" = 1 ] || fail "accepted $filter"
  log_has "Missing or invalid option" || fail "no message for $filter"
done

step "Unexpected host key is refused"
start_server
# A valid key that is not the server's: Hetzner's built-in default.
write_options "$REMOTE_PASS" 'del(.host_key)'
start_addon
wait_for 60 "refusal" log_has "host key is not the expected one"
box_mounted && fail "mounted despite wrong host key"
host_mount 2>/dev/null && fail "share accessible without a mount"

step "Wrong password"
write_options "wrong-password"
start_addon
wait_for 60 "login error" log_has "Login refused"
box_mounted && fail "mounted with wrong password"

step "Healthy path"
write_options "$REMOTE_PASS"
start_addon
wait_for 60 "mount" box_mounted
host_mount || fail "host mount failed"
echo hello >"$HOST_MNT/hello"
[ "$(docker exec sb-server cat /data/hello)" = hello ] || fail "file did not reach the server"
[ "$(cat "$HOST_MNT/hello")" = hello ] || fail "read back"
# shellcheck disable=SC2016 # expands in the inner shell on every retry
wait_for 60 "healthy" sh -c '[ "$(docker inspect -f "{{.State.Health.Status}}" sb-addon)" = healthy ]'

step "Traffic to the server is encrypted"
marker="PLAINTEXT-MARKER-$RANDOM$RANDOM"
docker run -d --name sb-dump --network host --cap-add NET_ADMIN --cap-add NET_RAW alpine:3.25.1 \
  sh -c 'apk add -q tcpdump || exit 1
         tcpdump -i any -U -s 0 -w /wire.pcap host 172.31.250.2 &
         exec tcpdump -i lo -U -s 0 -w /lo.pcap port 445' >/dev/null
wait_for 60 "network capture" docker exec sb-dump pgrep -f "wire.pcap"
wait_for 60 "loopback capture" docker exec sb-dump pgrep -f "lo.pcap"
sleep 3
for _ in $(seq 2000); do echo "$marker"; done >"$HOST_MNT/marker"
sync
[ "$(docker exec sb-server grep -cx "$marker" /data/marker)" = 2000 ] || fail "marker not written"
sleep 3
docker stop -t 3 sb-dump >/dev/null
docker cp sb-dump:/wire.pcap "$WORK/wire.pcap"
docker cp sb-dump:/lo.pcap "$WORK/lo.pcap"
# Positive control: the local, unencrypted leg shows the marker, so the capture works.
grep -aq "$marker" "$WORK/lo.pcap" || fail "capture does not see the marker at all"
grep -aq "$marker" "$WORK/wire.pcap" && fail "plaintext on the wire"
# The file must have crossed the captured link, or the check above proves nothing.
[ "$(stat -c %s "$WORK/wire.pcap")" -gt 40000 ] || fail "capture missed the transfer"

step "Share is loopback only and needs a password"
listen=$(ss -Hlntp | grep '"smbd"' | awk '{print $4}')
[ "$listen" = 127.0.0.2:445 ] || fail "smbd listens on: $listen"
lan_ip=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p')
timeout 5 bash -c "</dev/tcp/$lan_ip/445" 2>/dev/null && fail "reachable on $lan_ip"
docker run --rm --network "$NET" alpine:3.25.1 nc -w 5 172.31.250.1 445 </dev/null 2>/dev/null \
  && fail "reachable from another machine on the network"
mkdir "$WORK/anon"
mount -t cifs //127.0.0.2/storagebox "$WORK/anon" -o guest 2>/dev/null && fail "guest access"
mount -t cifs //127.0.0.2/storagebox "$WORK/anon" -o "vers=1.0,credentials=$WORK/hostcred" 2>/dev/null \
  && fail "SMB1 accepted"

step "Disk full is reported to the writer"
dd if=/dev/zero of="$HOST_MNT/fill" bs=1M count=80 conv=fsync 2>/dev/null && fail "write on a full disk succeeded"
rm -f "$HOST_MNT/fill"

step "Server gone, then mount gone: writes fail and nothing lands locally"
docker stop -t 1 sb-server >/dev/null
timeout 150 sh -c "echo lost >'$HOST_MNT/during-outage'" 2>/dev/null && fail "write succeeded without server"
docker exec sb-addon umount -l /mnt/box 2>/dev/null || true
timeout 150 sh -c "echo lost >'$HOST_MNT/after-umount'" 2>/dev/null && fail "write succeeded without mount"
box_mounted && fail "still mounted"
[ -z "$(docker exec sb-addon find /mnt/box -mindepth 1)" ] || fail "data in the local mount point"
umount -l "$HOST_MNT"
host_mount 2>/dev/null && fail "new connection accepted without mount"

step "Reconnect"
# The tmpfs is emptied by a restart, which is irrelevant here.
docker start sb-server >/dev/null
wait_for 330 "reconnect" box_mounted
sleep 2
host_mount || fail "host mount after reconnect"
echo again >"$HOST_MNT/again"
[ "$(docker exec sb-server cat /data/again)" = again ] || fail "write after reconnect"

step "A dead sshfs process is replaced"
umount "$HOST_MNT"
old=$(docker exec sb-addon pgrep -x sshfs)
docker exec sb-addon kill -9 "$old"
# shellcheck disable=SC2016 # expands in the inner shell on every retry
wait_for 90 "new sshfs" sh -c 'new=$(docker exec sb-addon pgrep -x sshfs) && [ "$new" != '"$old"' ]'
wait_for 30 "mount" box_mounted
sleep 2
host_mount || fail "host mount after sshfs crash"
[ "$(cat "$HOST_MNT/again")" = again ] || fail "read after sshfs crash"

step "No credentials in logs, process list or environment"
# Patterns come from a file so that grep's own command line does not contain them.
printf '%s\n' "$REMOTE_PASS" "$LOCAL_PASS" 'r3mote,pa' 'l0cal,pa' >"$WORK/secrets"
leaks=$({
  addon_log
  docker inspect -f '{{json .Config.Env}} {{json .Args}}' sb-addon
  ps -eo args
} | grep -cF -f "$WORK/secrets" || true)
[ "$leaks" = 0 ] || fail "credentials leaked"
[ "$(docker exec sb-addon stat -c '%a %u' /tmp/sb/password)" = "600 0" ] || fail "password file mode"

step "Clean stop and restart"
umount "$HOST_MNT"
docker stop -t 30 sb-addon >/dev/null
[ "$(docker inspect -f '{{.State.ExitCode}}' sb-addon)" = 0 ] || fail "unclean exit"
log_has Stopping || fail "no clean shutdown"
docker start sb-addon >/dev/null
wait_for 60 "mount after restart" box_mounted

step "AppArmor denials"
if dmesg | sed -n "/$MARKER/,\$p" | grep 'apparmor="DENIED".*profile="storagebox"'; then fail "profile denies something"; fi

printf '\nALL TESTS PASSED\n'
