# Disposable stand-in for a Storage Box. Test credentials only.
FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
RUN apk add --no-cache samba-common-tools=~4.23 samba-server=~4.23 \
    && adduser -D -H -u 1000 u1-sub1
# ENCRYPT=off simulates a server that cannot encrypt. /data is a small tmpfs ("disk full").
CMD ["/bin/sh", "-c", "set -e; printf '[global]\\nserver min protocol = SMB3_11\\nserver smb encrypt = %s\\n[u1-sub1]\\npath = /data\\nvalid users = u1-sub1\\nread only = no\\n' \"${ENCRYPT:-required}\" >/etc/samba/smb.conf; printf '%s\\n%s\\n' \"$PASS\" \"$PASS\" | smbpasswd -s -a u1-sub1; chown u1-sub1 /data; exec smbd --foreground --no-process-group --debug-stdout"]
