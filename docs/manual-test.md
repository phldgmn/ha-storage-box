# Manual test on the device

Run on Home Assistant OS (ODROID-C4). Use a fresh sub-account with no important data.
Make a full backup first. "Host shell" means the Advanced SSH add-on with protection
mode off, or the HAOS debug console; turn protection mode on again afterwards.

Record pass/fail and the add-on log for every step.

## Setup

1. Publish release `v0.2.0` (or copy `storagebox/` to `/addons/` and delete the `image:`
   line to build on the device).
2. Install and configure as in [DOCS.md](../storagebox/DOCS.md). Enable Watchdog.
   - Expected: log `Connected over SSH (encrypted)`, state healthy, no AppArmor
     errors in **Settings → System → Logs → Host**.
3. Add the network storage with the values from DOCS.md.
   - Expected: created without error, appears under Media.

## Functional

4. Upload a small file in the Media browser; check it in the Hetzner web access or SFTP.
5. Copy a file larger than 4 GB to `/media/storagebox`; compare `sha256sum` of both ends.
6. Play a video from the folder. Expected: no stutter at its bitrate.
7. Note RAM and CPU of the add-on while idle and while copying.

## Security

8. Host shell: `grep storagebox /proc/mounts; ss -tnp | grep ':22 '`.
   - Expected: the connection to the Storage Box is `ssh` to port 22.
9. Host shell: `ss -lntp | grep 445`. Expected: `smbd` only on `127.0.0.2:445`.
10. From another computer on the LAN: `nc -vz <ha-ip> 445`. Expected: refused
    (unless the official Samba share add-on runs; then `smbclient -L <ha-ip> -N` must
    not list `storagebox`).
11. Add-on log: search for both passwords. Expected: not found.

## Failure cases

12. **Add-on stopped:** stop it, then in the host shell
    `echo x > /mnt/data/supervisor/media/storagebox/x`.
    - Expected: an error. After starting the add-on the folder works again and no
      `x` exists locally or remotely.
13. **Add-on restart** while idle. Expected: access works again within a minute without
    touching the storage settings.
14. **Host reboot** (Settings → System → Restart → Reboot). Expected: add-on connects,
    folder works within 2 minutes; a "mount failed" repair may appear and clears on
    Reload or within 15 minutes. Note whether it did.
15. **No internet at boot:** unplug the router's WAN, reboot Home Assistant.
    - Expected: Home Assistant boots normally; add-on log retries; writing to the folder
      fails. Reconnect WAN: works within 5 minutes without any action.
16. **Outage during a copy:** start a 1 GB copy, unplug WAN for 3 minutes, replug.
    - Expected: the copy stalls, then finishes or reports an error; never a silent
      truncated success (compare checksums). Home Assistant stays usable.
17. **Long outage:** WAN off for 30 minutes, meanwhile open the Media browser. Expected:
    error for this folder only, no permanent hang; recovers afterwards.
18. **Shutdown during outage:** WAN off, then reboot. Expected: reboot completes within
    about 2 minutes.
19. **Wrong password:** change `password`, restart. Expected: `Login refused`.
20. **Blocked port:** block outgoing TCP 22 to the Storage Box on the router, restart the
    add-on. Expected: `Cannot connect to ... on port 22`.
21. **Box full** (only on a small disposable quota; optional). Expected: copy fails with
    "No space left", log warns.
22. **Memory pressure:** copy 10 GB while the rest of your setup runs normally. Watch for
    hangs or out-of-memory entries in the host log. This is the least tested risk.

When 1 to 18 pass, the `stage: experimental` flag can be removed.
