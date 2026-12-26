# Hetzner Storage Box for Home Assistant

An add-on (app) that makes a Hetzner Storage Box appear as **Media** network storage in
Home Assistant OS: encrypted over the internet, with no local copy and no disk cache.

> **Experimental.** Tested in a Linux VM and CI against a disposable SFTP server, and the
> SSHFS mount against a real Storage Box. Not yet verified on Home Assistant OS.

```mermaid
flowchart LR
  A[Supervisor mount] -->|SMB on 127.0.0.2| B[Samba in the add-on]
  B --> C[SSHFS mount]
  C -->|SFTP over SSH, port 22| D[Storage Box]
```

It connects with SFTP because some providers (Telia, for one) block port 445, which SMB
needs, and the Supervisor's network storage cannot do SFTP.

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

- a server with an unexpected host key is refused;
- the data written by the test is not visible on the wire;
- wrong password, invalid options, full disk, a killed `sshfs` process;
- smbd listens on 127.0.0.2 only; other addresses, guests and SMB1 are refused;
- with the server or mount gone, writes fail and nothing is written locally;
- reconnect, clean stop, restart;
- no credentials in logs, process arguments or environment;
- no AppArmor denials.

By hand against a real Storage Box (SSHFS and Samba, not the published image): writes at
any position, truncate, append, rename, integrity after reconnecting, connection loss.

Not tested: Home Assistant OS, ODROID-C4, the Supervisor mount dialog, host reboot, memory
pressure on a small device, long-running stability.

## Development

```sh
sudo tests/integration.sh   # disposable Linux host with Docker, AppArmor, cifs and fuse only
```

CI tests each content version once and keeps the tested images. To release, bump
`version` in `storagebox/config.yaml`, wait for CI, then push the `vX.Y.Z` tag; the
release only tags those images.

Licence: [MIT](LICENSE)
