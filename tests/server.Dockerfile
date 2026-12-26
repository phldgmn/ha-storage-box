# Disposable stand-in for a Storage Box. Test credentials only.
FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
RUN apk add --no-cache openssh-server=~10.6 openssh-keygen=~10.6 openssh-sftp-server=~10.6 \
    && ssh-keygen -q -t rsa -N "" -f /etc/ssh/ssh_host_rsa_key \
    && adduser -D -H -h /data -u 1000 u1-sub1
# /data is a small tmpfs ("disk full").
CMD ["/bin/sh", "-c", "set -e; printf 'u1-sub1:%s\\n' \"$PASS\" | chpasswd; chown u1-sub1 /data; exec /usr/sbin/sshd -D -e -o PasswordAuthentication=yes -o 'Subsystem sftp internal-sftp' -o 'ForceCommand internal-sftp'"]
