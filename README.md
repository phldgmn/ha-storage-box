# Hetzner Storage Box for Home Assistant

An add-on (app) that makes a Hetzner Storage Box appear as **Media** network storage in
Home Assistant OS: encrypted over the internet, with no local copy and no disk cache.

> **Experimental.** Tested only in a Linux VM and CI against a disposable Samba server,
> not yet on Home Assistant OS or a real Storage Box.

```mermaid
flowchart LR
  A[Supervisor mount] -->|SMB on 127.0.0.2| B[Samba in the add-on]
  B --> C[CIFS mount with seal]
  C -->|SMB 3.1.1 encrypted| D[Storage Box]
```

The add-on exists because the Supervisor's network storage cannot set the `seal` option
that Hetzner needs for encryption.

## Install

1. In Home Assistant, open **Settings → Apps → App store**, menu **Repositories**, and add
   `https://github.com/phldgmn/ha-storage-box`.
2. Install **Hetzner Storage Box** and follow its [documentation](storagebox/DOCS.md).

## More

- [Setup, values, troubleshooting, limitations](storagebox/DOCS.md)
- [Feasibility notes and risks](docs/feasibility.md)
- [Manual test plan](docs/manual-test.md)
- [Security policy](SECURITY.md)

## What has been tested

Automatically (`tests/integration.sh`, against a Samba server that requires encryption):

- the mount is `vers=3.1.1,seal`; a server without encryption is refused;
- the marker written by the test is not visible on the wire, and SMB3 encrypted frames are;
- wrong password, invalid options, full disk;
- smbd listens on 127.0.0.2 only; other addresses, guests and SMB1 are refused;
- with the server or mount gone, writes fail and nothing is written locally;
- reconnect, clean stop, restart;
- no credentials in logs, process arguments or environment;
- no AppArmor denials.

Not tested: Home Assistant OS, ODROID-C4, a real Storage Box, the Supervisor mount dialog,
host reboot, memory pressure on a small device, long-running stability.

## Development

```sh
sudo tests/integration.sh   # disposable Linux host with Docker, AppArmor and cifs only
```

CI tests each content version once and keeps the tested images. To release, bump
`version` in `storagebox/config.yaml`, wait for CI, then push the `vX.Y.Z` tag; the
release only tags those images.

Licence: [MIT](LICENSE)
