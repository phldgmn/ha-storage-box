# Feasibility (Phase 0)

Checked 2026-12-26 against Supervisor 2026.12.4, HAOS 18.5 (kernel 6.18.58) and the
current Hetzner docs.

**Verdict: go.** The design works in a Linux VM simulation. It has not been run on real
Home Assistant OS or against a real Storage Box; see [manual-test.md](manual-test.md).

"Measured" below means: Ubuntu 24.04 VM (kernel 6.8, aarch64, AppArmor enforcing), an
add-on-like container, a Samba server with `server smb encrypt = required`, and a host
mount with the exact option list Supervisor builds.

## 1. Can an add-on mount CIFS with `seal`?

Yes.

- The HAOS 18.5 ODROID-C4 kernel config has `CONFIG_CIFS=m` and AppArmor.
- Capabilities `SYS_ADMIN` and `DAC_READ_SEARCH` (both allowed in `privileged`) plus a
  custom AppArmor profile are enough. No `full_access`, no unconfined AppArmor.
- Measured: `/proc/mounts` shows `vers=3.1.1,...,seal`.
- Not checked: HAOS itself.

Hetzner: SMB support and External Reachability must be enabled, `seal` is required for
encryption, a sub-account's share name is its user name (the main account's is
`backup`), and there is a limit of 10 simultaneous connections per account
([SMB docs](https://docs.hetzner.com/storage/storage-box/access/access-smb-cifs/),
[overview](https://docs.hetzner.com/storage/storage-box/general/)).

## 2. Can Samba re-export the mount?

Yes, for a media share with a single SMB client (the host).

| Topic | Result |
|---|---|
| Large files | Measured: 5 GiB write through both layers. |
| Locking | `flock` works on the host mount. `posix locking = no`, inner mount `nobrl`: locks are arbitrated by the local Samba only, not by the Storage Box. |
| Oplocks/leases | Must stay on for the host. Measured with 15 ms added latency, 64 KiB reads: about 190 MB/s with, 3.8 MB/s without. |
| xattrs | Measured: `user.*` set/get works on the host mount (against a Samba test server). |
| Change notification | Only changes made through this mount are reported. Changes made by other Storage Box clients are not. |
| Remote changes | Because of leases, the host may show stale content for a file it has open while another client changes it. |

## 3. Can the Supervisor mount reach Samba in the add-on?

Yes. With `host_network: true`, Samba binds **127.0.0.2:445** only.

- Supervisor mounts are host systemd units, so they share the loopback interface.
- 127.0.0.2 instead of 127.0.0.1: the official Samba share add-on binds `lo`
  (127.0.0.1) on port 445 [from memory, not re-read].
- Port 445 means no port has to be entered. This matters: Supervisor's API accepts
  `port` (`supervisor/mounts/validate.py`), but the frontend's mount dialog
  (`dialog-mount-view.ts`) has no port field.
- Server is entered as `127.0.0.2`, share as `storagebox`.
- Residual exposure: other processes and `host_network` add-ons on the same host can
  reach the port. It requires a password; guests are refused.

## 4. What happens at boot?

Supervisor loads network mounts before add-ons start, so the first probe fails.
Supervisor 2026.12.4 arms a systemd **automount** for each mount
(`supervisor/mounts/mount.py`):

- the path stays covered by autofs, so nothing can be written into an empty directory;
- the next access after the add-on is ready performs the mount;
- a "mount failed" repair can appear and is cleared by Supervisor's periodic
  reconcile (every 15 minutes) or by pressing Reload.

So no Supervisor API access and no `hassio_role` is needed. Not verified on a device.

Creating the mount in the UI requires the add-on to be running and connected.

## 5. Loopback mount risks

| Risk | Assessment |
|---|---|
| Writeback deadlock under memory pressure (kernel waits for user-space smbd, smbd needs memory) | The inner mount uses `cache=none`, so it holds no dirty pages; there is one writeback layer, not two. Both mounts are `soft`, so requests can fail rather than wait forever. A 5 GiB write in a 4 GiB VM completed. **Not proven impossible**, and not tested on the ODROID-C4. |
| Internet drops during a write | Measured (server frozen for 100 s): the writer stalled, then finished without error. |
| Internet down, packets dropped | Measured: operations returned "Host is down" after 20 to 90 s. No permanent hang. Callers (for example the media browser) block for that long. |
| Shutdown | Supervisor mounts use lazy unmount and `soft`. The add-on stops smbd and unmounts on SIGTERM. Host reboot is not tested. |

None of these makes the design unreliable enough to stop. The first is the one to watch
on the device.

## Alternative if the loopback design fails on the device

Run the `seal` mount directly on the host (needs a HAOS change or an upstream
Supervisor option for extra mount options). That removes Samba and the loopback entirely
and is the better long-term fix: a feature request for `seal` in
`home-assistant/supervisor`.
