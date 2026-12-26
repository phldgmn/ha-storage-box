# Changelog

## 0.2.0

- Connects with SFTP on port 22 instead of SMB on port 445, which some providers block.
- The `share` option is gone. Leave `server` empty.
- New optional `host_key`; Hetzner's key is built in.
- SMB support no longer needs to be enabled; External reachability still does.

## 0.1.0

First experimental release.
