# Hetzner Storage Box

## 1. Prepare the Storage Box (Hetzner Console)

1. Create a **sub-account** (recommended: it sees only its own directory). Set a long
   random password.
2. In **Change settings** of the Storage Box and the sub-account, enable **SMB support**
   and **External reachability**. It can take a few minutes to take effect.

## 2. Configure the add-on

| Option | Value |
|---|---|
| `username` | `uXXXXX-subN` (or `uXXXXX`) |
| `password` | that account's password |
| `smb_password` | a **new** password, 8 characters or more, only for the local share |
| `server` | leave empty (`<username>.your-storagebox.de`) |
| `share` | leave empty (sub-account: the user name; main account: `backup`) |

Turn on **Start on boot** and **Watchdog**, start the add-on and check that the log says
`Connected, encrypted (SMB 3.1.1 seal)`.

## 3. Add the network storage

**Settings → System → Storage → Add network storage**, while the add-on is connected:

| Field | Value |
|---|---|
| Name | for example `storagebox` |
| Usage | **Media** |
| Type | Samba/Windows (CIFS) |
| Server | `127.0.0.2` |
| Remote share | `storagebox` |
| Username | `homeassistant` |
| Password | your `smb_password` |
| CIFS version | Auto |

The files appear under **Media** and at `/media/storagebox`.

Do not use it as a **Backup** location without thinking it through: it is not tested, and
the backup would contain the passwords of this add-on.

## Troubleshooting

The add-on log states the cause.

| Log message or symptom | What to do |
|---|---|
| `Missing or invalid option(s)` | Correct the named option. |
| `Login refused` | Check user name and password; enable SMB support. The add-on retries only every 5 minutes. Restart it after fixing. |
| `Cannot resolve ...` | No internet or DNS yet. It retries by itself. |
| `Cannot reach ... on port 445` | Check internet and **External reachability**. Many routers and providers block outgoing port 445; FRITZ!Box has a NetBIOS filter to disable. |
| `does not offer encrypted SMB 3.1.1` | The server cannot encrypt. The add-on will not connect. |
| `Share ... not found` | Sub-account share is the user name, main account share is `backup`. |
| `Storage Box is almost full` / "No space left" | Delete files or upgrade the plan. |
| `Samba stopped` | Something else uses port 445 on 127.0.0.2. |
| Repair "mount failed" after a reboot | The Supervisor probed before the add-on was ready. Open the storage and press **Reload**, or wait up to 15 minutes. |
| Media folder gives errors | The add-on is stopped or the box unreachable. This is intended: nothing is written locally. |

## Limitations

- Experimental; not yet verified on Home Assistant OS.
- Needs `SYS_ADMIN`, `DAC_READ_SEARCH` and the host network. This lowers the add-on's
  security rating.
- While the internet is down, access to the folder can block for 20 to 90 seconds or
  longer before it fails.
- A write that is in progress when the connection drops can fail; check important copies.
- Hetzner allows 10 simultaneous connections per account. This add-on uses one.
- Changes made by other clients are not announced, and a file that is open here may show
  old content until reopened.
- File locks are only honoured locally, not against other Storage Box clients.
- Unix permissions, symlinks and ownership are not preserved.
- Speed is limited by your upload/download rate, the ODROID-C4's CPU (encryption) and
  Hetzner's shared hosts.
- Nothing is cached on disk. Linux still caches data in RAM.
- The options, including passwords, are stored by Home Assistant and included in backups.

## Removing

Delete the network storage first, then stop and uninstall the add-on.
