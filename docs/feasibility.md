# Feasibility

Checked 2026-12-26 against Supervisor 2026.12.4, HAOS 18.5 and the Hetzner docs.

**Verdict: go, over SFTP.** Not yet run on real Home Assistant OS.

## Why not SMB

Version 0.1.0 mounted the box with CIFS and `seal`. It worked in tests, but the target
connection (Telia) blocks outgoing port 445. Port 22 is open. WebDAV was rejected: it
uploads whole files, so writing inside a file needs a local cache.

## SSHFS

- Kernel: `CONFIG_FUSE_FS=m` in HAOS's Amlogic kernel config (ODROID-C4). The add-on gets
  `/dev/fuse` and `SYS_ADMIN`, with a custom AppArmor profile.
- Port 22 offers an RSA host key only; it matched Hetzner's published fingerprint.
- Against a real Storage Box (not on HAOS): writes at any position, truncate, append,
  fsync, rename over an existing file and content after reconnecting were correct.
- Connection cut during a write: the writer got an I/O error after 45 to 50 s. The same
  mount worked again afterwards.
- No file cache on disk was found.
- Speed: about 1 MB/s on a line that could not go faster; through the whole chain against a
  local server with 50 ms delay, 14.7 MB/s download. The ODROID-C4 is not measured.

## Re-export and Supervisor mount

- `host_network: true`, Samba on **127.0.0.2:445** only. The mount dialog has no port
  field, and 127.0.0.2 avoids the official Samba add-on on 127.0.0.1.
- Supervisor mounts are host systemd units, so they share the loopback interface.
- At boot the first probe fails; Supervisor arms an automount, so nothing can be written
  into an empty directory and the next access mounts it. No API access or `hassio_role`
  needed. Not verified on a device.
- Oplocks stay on for the host; without them streaming is far slower with latency.
- Only changes made through this mount are announced, and an open file can show stale
  content if another client changes it. Locks are local only.

## Open risks

- A loopback mount can in theory deadlock under memory pressure. The host mount is `soft`,
  so requests fail rather than wait forever. Not tested on the device.
- Callers block for the duration of the SSH timeout when the internet drops.
- Host reboot and long-running stability are untested.
