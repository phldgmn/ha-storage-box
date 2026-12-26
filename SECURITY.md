# Security policy

## Reporting

Report vulnerabilities privately through this repository's **Security** tab
("Report a vulnerability"). Do not open a public issue and do not include passwords,
host names or user names of a real Storage Box.

Only the latest release is supported. This is a volunteer project without a response
time guarantee.

## Model

Protected:

- Traffic to the Storage Box: SFTP over SSH. The server's host key is pinned (Hetzner's
  published key is built in); an unexpected key is refused.
- The local re-export: bound to 127.0.0.2, password required, no guests, SMB2 or newer.
- Credentials: read from the add-on options and written to a root-only file in tmpfs.
  Sent to `sshfs` on standard input.
  Never put on command lines, in the environment or in logs.

Not protected:

- The add-on has `SYS_ADMIN`, `/dev/fuse` and the host network. An attacker who
  takes over the add-on has powerful access to the host; the AppArmor profile limits
  but does not remove this.
- Home Assistant itself stores add-on options (including both passwords) on disk in
  plain text, and they are part of backups. Use a Storage Box **sub-account** and
  encrypted backups.
- Other processes and `host_network` add-ons on the same device can connect to the
  local share if they know its password.
- Files are stored unencrypted on the Storage Box. Encryption covers transport only.
