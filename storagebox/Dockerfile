FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

# "~" pins the upstream version and still accepts Alpine's security revisions.
RUN apk add --no-cache \
      jq=~1.8 \
      openssh-client-default=~10.6 \
      samba-common-tools=~4.23 \
      samba-server=~4.23 \
      sshfs=~3.7 \
    && adduser -D -H -s /sbin/nologin -u 1000 homeassistant \
    # Mode 000: the unprivileged SMB user cannot enter or write it while nothing is mounted.
    && mkdir -p /mnt/box \
    && chmod 000 /mnt/box \
    # smbd insists on a core dump directory below its log directory; keep it in tmpfs.
    && rm -rf /var/log/samba && ln -s /tmp/sb/log /var/log/samba

COPY smb.conf /etc/samba/smb.conf
COPY --chmod=755 run.sh /usr/local/bin/run.sh

ARG BUILD_VERSION=dev
LABEL io.hass.type="addon" \
      io.hass.version="${BUILD_VERSION}" \
      org.opencontainers.image.source="https://github.com/phldgmn/ha-storage-box" \
      org.opencontainers.image.licenses="MIT"

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
  CMD ["smbcontrol", "smbd", "ping"]

CMD ["/usr/local/bin/run.sh"]
